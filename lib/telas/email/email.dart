// O e-mail da empresa dentro do app: pastas, lista e leitura (ou a tela de escrever).
//
// ⚠️ Só existe para quem tem caixa (`c.email.tem`). O servidor confere a cada pedido se a
// caixa é desta pessoa; aqui nada é decidido, só desenhado.
//
// O que a pessoa faz aparece na hora (a mensagem sai da lista, o número muda) e o servidor
// confirma em seguida; se ele recusar, a lista é relida.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../servicos/controle.dart';
import '../../tema.dart';
import '../../widgets/comum.dart';
import '../../widgets/topo.dart' show Selo;
import 'ajustes.dart';
import 'email_api.dart';
import 'escrever.dart';
import 'mensagem_email.dart';
import 'pecas.dart';

class TelaEmail extends StatefulWidget {
  final Controle c;
  final bool ativa;

  /// A caixa pedida pelo aviso clicado (0 = nenhuma).
  final ValueNotifier<int> pedida;
  const TelaEmail(this.c, {super.key, required this.ativa, required this.pedida});

  @override
  State<TelaEmail> createState() => _TelaEmailState();
}

class _TelaEmailState extends State<TelaEmail> {
  Controle get c => widget.c;
  late EmailApi _api = EmailApi(c.api);
  ConfigEmail? _cfg;
  String _erroAbrir = '';
  bool _abrindo = false;

  List<PastaEmail> _pastas = const [];
  EspacoEmail? _espaco;

  String _pasta = 'INBOX', _papel = 'entrada', _ver = '', _erroLista = '';
  Map<String, Object?> _filtro = const {};
  List<ItemEmail> _itens = const [];
  int _total = 0, _pagina = 1, _paginas = 1, _pedido = 0;
  bool _carregando = false, _girando = false;
  final Set<int> _sel = {};
  int _ultimo = 0;

  int _uid = 0, _leitura = 0;
  MensagemEmail? _msg;
  String _erroMsg = '';

  CartaInicial? _carta;
  EmailApi? _apiCarta;
  ConfigEmail? _cfgCarta;
  GlobalKey<EscreverEmailState> _chave = GlobalKey();
  bool _escrevendo = false, _preparando = false;

  final _busca = TextEditingController();
  final _rolagem = ScrollController();
  Timer? _t;

  @override
  void initState() {
    super.initState();
    c.email.mudou.addListener(_mudouNoServidor);
    widget.pedida.addListener(_foiPedida);
    // Na caixa compartilhada, outra pessoa mexe na mesma lista sem o número mudar.
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (widget.ativa && _cfg != null && _pagina == 1 && c.alertas.janelaEmFoco && _cfg!.atual.compartilhada) _carregar(false);
    });
    if (widget.ativa) WidgetsBinding.instance.addPostFrameCallback((_) => _entrou());
  }

  @override
  void didUpdateWidget(covariant TelaEmail old) {
    super.didUpdateWidget(old);
    if (old.ativa == widget.ativa) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.ativa ? _entrou() : c.email.naTela = 0);
  }

  @override
  void dispose() {
    _t?.cancel();
    c.email.mudou.removeListener(_mudouNoServidor);
    widget.pedida.removeListener(_foiPedida);
    c.email.naTela = 0;
    _busca.dispose();
    _rolagem.dispose();
    super.dispose();
  }

  void _pinta() {
    if (mounted) setState(() {});
  }

  void _falha(Object e) {
    if (mounted) avisar(context, erroDe(e), erro: true);
  }

  /* --------------------------- abrir --------------------------- */

  void _entrou() {
    if (!mounted || !widget.ativa) return;
    if (_cfg == null) {
      final pedida = widget.pedida.value;
      widget.pedida.value = 0;
      unawaited(_abrirCaixa(pedida > 0 ? pedida : c.arm.pref<int>('email_caixa', 0)));
      return;
    }
    c.email.naTela = _api.caixa;
    if (widget.pedida.value > 0) return _foiPedida();
    _renovar();
  }

  void _foiPedida() {
    final id = widget.pedida.value;
    if (id <= 0 || !mounted || _cfg == null || !widget.ativa) return;
    widget.pedida.value = 0;
    if (id != _api.caixa) {
      unawaited(_abrirCaixa(id));
    } else if (_pasta != 'INBOX' || _filtrando) {
      _abrirPasta('INBOX');
    } else {
      _renovar();
    }
  }

  Future<void> _abrirCaixa(int qual) async {
    if (_abrindo) return;
    setState(() {
      _abrindo = true;
      _erroAbrir = '';
    });
    final nova = EmailApi(c.api);
    try {
      ConfigEmail cfg;
      try {
        cfg = await nova.abrir(qual);
      } catch (_) {
        // A caixa lembrada pode não ser mais desta pessoa: abre a dela.
        if (qual <= 0) rethrow;
        cfg = await nova.abrir();
      }
      if (!mounted) return;
      _api = nova;
      _cfg = cfg;
      _pastas = const [];
      _espaco = null;
      c.arm.definir('email_caixa', cfg.caixa);
      if (widget.ativa) c.email.naTela = cfg.caixa;
      _abrindo = false;
      _abrirPasta('INBOX');
      unawaited(_carregarPastas().catchError((_) {}));
    } catch (e) {
      if (!mounted) return;
      _abrindo = false;
      _cfg == null ? setState(() => _erroAbrir = erroDe(e)) : _falha(e);
      _pinta();
    }
  }

  void _renovar() {
    if (_cfg == null) return;
    if (_pagina == 1) unawaited(_carregar(false));
    unawaited(_carregarPastas().catchError((_) {}));
  }

  void _mudouNoServidor() {
    if (c.email.mudou.value.$1 == _api.caixa && _cfg != null) _renovar();
  }

  /* --------------------------- pastas --------------------------- */

  PastaEmail? _daPasta(String n) => _pastas.where((p) => p.nome == n).firstOrNull;

  Future<void> _carregarPastas() async {
    final a = _api;
    final (l, e) = await a.pastas();
    if (!mounted || a != _api) return;
    _pastas = l;
    _espaco = e;
    final ent = l.where((p) => p.papel == 'entrada').firstOrNull;
    if (ent != null) c.email.daTela(a.caixa, ent.novas);
    _pinta();
  }

  void _abrirPasta(String n) {
    _pasta = n;
    _papel = _daPasta(n)?.papel ?? (n == 'INBOX' ? 'entrada' : '');
    _pagina = 1;
    _ver = '';
    _filtro = const {};
    _itens = const [];
    _total = 0;
    _sel.clear();
    _busca.clear();
    _fecharMsg();
    unawaited(_carregar(true));
  }

  Future<void> _novaPasta() async {
    final n = await pedirTexto(context, 'Nova pasta', sim: 'Criar');
    if (n == null) return;
    try {
      await _api.pasta('criar', nome: n);
      await _carregarPastas();
      if (mounted) avisar(context, 'Pasta criada.');
    } catch (e) {
      _falha(e);
    }
  }

  Future<void> _opcaoPasta(PastaEmail p, String o) async {
    try {
      if (o == 'renomear') {
        final n = await pedirTexto(context, 'Mudar o nome da pasta', valor: p.rotulo, sim: 'Salvar');
        if (n == null) return;
        final nova = await _api.pasta('renomear', pasta: p.nome, nome: n);
        if (_pasta == p.nome) _pasta = nova;
      } else {
        if (!await perguntar(context, 'Excluir a pasta ${p.rotulo}?', texto: 'Só sai a pasta. Ela precisa estar vazia.', sim: 'Excluir', perigo: true)) return;
        await _api.pasta('excluir', pasta: p.nome);
        if (_pasta == p.nome) _abrirPasta('INBOX');
      }
      await _carregarPastas();
    } catch (e) {
      _falha(e);
    }
  }

  /* --------------------------- lista --------------------------- */

  bool get _filtrando => _ver.isNotEmpty || _filtro.isNotEmpty;

  Future<void> _carregar(bool espera) async {
    final n = ++_pedido, a = _api;
    if (espera) {
      _carregando = true;
      _erroLista = '';
      _pinta();
    }
    try {
      final r = await a.mensagens(_pasta, pagina: _pagina, filtro: {'novas': _ver == 'novas', 'estrela': _ver == 'estrela', ..._filtro});
      if (!mounted || n != _pedido || a != _api) return;
      _itens = r.itens;
      _total = r.total;
      _pagina = r.pagina;
      _paginas = r.paginas;
      _papel = r.papel;
      _erroLista = '';
      _sel.removeWhere((u) => !_itens.any((m) => m.uid == u));
      _alguemRespondeu();
      if (espera && _rolagem.hasClients) _rolagem.jumpTo(0);
    } catch (e) {
      if (!mounted || n != _pedido || !espera) return;
      _erroLista = erroDe(e);
      _itens = const [];
      _total = 0;
    }
    _carregando = false;
    _pinta();
  }

  /// Caixa compartilhada: com a mensagem aberta, mostra que outra pessoa respondeu.
  void _alguemRespondeu() {
    for (final i in _itens) {
      final por = i.por;
      if (por == null) continue;
      final m = _msg;
      if (m != null && m.uid == i.uid && m.por?.quando != por.quando) m.por = por;
      final e = _chave.currentState;
      if (e != null && _apiCarta?.caixa == _api.caixa && _carta?.pasta == _pasta && _carta?.uid == i.uid && !_jaAvisei.contains('${i.uid}-${por.quando}')) {
        _jaAvisei.add('${i.uid}-${por.quando}');
        // Resposta que já estava lá quando a pessoa começou a escrever não é novidade.
        if (por.quando * 1000 > _cartaEm) e.jaRespondida(i.uid, por);
      }
    }
  }

  final Set<String> _jaAvisei = {};
  int _cartaEm = 0;

  /// O número muda na hora; o servidor confirma na próxima leitura das pastas.
  void _contar(int d) {
    final p = _daPasta(_pasta);
    if (p == null || d == 0) return;
    p.novas = max(0, p.novas + d);
    if (p.papel == 'entrada') c.email.daTela(_api.caixa, p.novas);
  }

  Future<void> _marcarLida(List<int> uids, bool lida) async {
    var d = 0;
    for (final m in _itens) {
      if (uids.contains(m.uid) && m.lida != lida) {
        m.lida = lida;
        d += lida ? -1 : 1;
      }
    }
    _contar(d);
    _sel.clear();
    _pinta();
    try {
      await _api.marcar(_pasta, uids, 'lida', lida);
    } catch (e) {
      _falha(e);
      _renovar();
    }
  }

  Future<void> _estrela(ItemEmail m) async {
    void poe(bool v) {
      m.estrela = v;
      for (final x in _itens) {
        if (x.uid == m.uid) x.estrela = v;
      }
      if (_msg?.uid == m.uid) _msg!.estrela = v;
      _pinta();
    }

    final v = !m.estrela;
    poe(v);
    try {
      await _api.marcar(_pasta, [m.uid], 'estrela', v);
    } catch (e) {
      poe(!v);
      _falha(e);
    }
  }

  Future<void> _mover(List<int> uids, String para) async {
    if (uids.isEmpty) return;
    if (para == '@lixeira' && const {'lixeira', 'spam', 'rascunhos'}.contains(_papel)) {
      final n = uids.length;
      if (!await perguntar(context, n == 1 ? 'Apagar esta mensagem de vez?' : 'Apagar $n mensagens de vez?', texto: 'Não dá para recuperar depois.', sim: 'Apagar de vez', perigo: true)) return;
    }
    if (!mounted) return;
    final aberta = uids.contains(_uid), pos = _itens.indexWhere((m) => m.uid == _uid);
    final novas = _itens.where((m) => uids.contains(m.uid) && !m.lida).length;
    _itens = [for (final m in _itens) if (!uids.contains(m.uid)) m];
    _total = max(0, _total - uids.length);
    _sel.clear();
    _contar(-novas);
    if (aberta) {
      // Abre a seguinte, para quem está limpando a caixa.
      if (_itens.isNotEmpty && _papel != 'rascunhos' && pos >= 0 && !_escrevendo) {
        unawaited(_abrirMsg(_itens[min(pos, _itens.length - 1)].uid));
      } else {
        _fecharMsg();
      }
    }
    _pinta();
    final pasta = _pasta;
    try {
      final f = await _api.mover(pasta, uids, para);
      if (mounted) avisar(context, f);
      _renovarLista(pasta);
    } catch (e) {
      _falha(e);
      if (_pasta == pasta) unawaited(_carregar(true));
      unawaited(_carregarPastas().catchError((_) {}));
    }
  }

  void _renovarLista(String pasta) {
    if (_pasta == pasta) unawaited(_carregar(false));
    unawaited(_carregarPastas().catchError((_) {}));
  }

  Future<void> _escolherPasta(List<int> uids) async {
    final v = await escolher<String>(context, 'Mover para', [
      for (final p in _pastas)
        if (p.abre && p.nome != _pasta && p.papel != 'rascunhos' && p.papel != 'enviados')
          (p.nome, p.nome.contains('/') && p.papel.isEmpty ? p.nome.replaceAll('/', ' › ') : p.rotulo, iconePasta(p.papel)),
    ]);
    if (v != null) await _mover(uids, v);
  }

  Future<void> _esvaziar() async {
    if (!await perguntar(context, 'Apagar $_total ${_total == 1 ? 'mensagem?' : 'mensagens?'}', texto: 'Elas saem de vez do servidor e não dá para recuperar.', sim: 'Apagar de vez', perigo: true)) return;
    try {
      await _api.pasta('esvaziar', pasta: _pasta);
      _fecharMsg();
      unawaited(_carregar(true));
      await _carregarPastas();
    } catch (e) {
      _falha(e);
    }
  }

  void _selecionar(int uid, bool liga) {
    final ids = [for (final m in _itens) m.uid], a = ids.indexOf(_ultimo), b = ids.indexOf(uid);
    final faixa = HardwareKeyboard.instance.isShiftPressed && a >= 0 && b >= 0 ? ids.sublist(min(a, b), max(a, b) + 1) : [uid];
    setState(() {
      liga ? _sel.addAll(faixa) : _sel.removeAll(faixa);
      _ultimo = uid;
    });
  }

  void _buscar() {
    final q = _busca.text.trim();
    _filtro = {..._filtro}..remove('q');
    if (q.isNotEmpty) _filtro = {..._filtro, 'q': q};
    _pagina = 1;
    _sel.clear();
    unawaited(_carregar(true));
  }

  void _limparFiltro() {
    _busca.clear();
    _filtro = const {};
    _ver = '';
    _pagina = 1;
    unawaited(_carregar(true));
  }

  Future<void> _maisFiltros() async {
    final r = await showDialog<Map<String, Object?>>(context: context, builder: (_) => _Filtros(_filtro));
    if (r == null || !mounted) return;
    final q = _busca.text.trim();
    _filtro = {if (q.isNotEmpty) 'q': q, ...r};
    _pagina = 1;
    _sel.clear();
    unawaited(_carregar(true));
  }

  /* --------------------------- leitura --------------------------- */

  void _fecharMsg() {
    _leitura++;
    _uid = 0;
    _msg = null;
    _erroMsg = '';
    _pinta();
  }

  Future<void> _abrirMsg(int uid, {bool imagens = false}) async {
    final n = ++_leitura, a = _api;
    if (_escrevendo) _chave.currentState?.minimizar();
    if (_uid != uid) {
      _uid = uid;
      _msg = null;
    }
    _erroMsg = '';
    _escrevendo = false;
    _pinta();
    try {
      final m = await a.mensagem(_pasta, uid, imagens: imagens);
      if (!mounted || n != _leitura || a != _api) return;
      _msg = m;
      final i = _itens.where((x) => x.uid == uid).firstOrNull;
      if (i != null && !i.lida) {
        i.lida = true;
        _contar(-1);
      }
    } catch (e) {
      if (!mounted || n != _leitura) return;
      _erroMsg = erroDe(e);
      unawaited(_carregar(false));
    }
    _pinta();
  }

  void _agir(AcaoEmail a) {
    final m = _msg;
    if (m == null) return;
    final u = [m.uid];
    switch (a) {
      case AcaoEmail.responder:
        _responder('responder', m.uid);
      case AcaoEmail.todos:
        _responder('todos', m.uid);
      case AcaoEmail.encaminhar:
        _responder('encaminhar', m.uid);
      case AcaoEmail.arquivar:
        _mover(u, '@arquivo');
      case AcaoEmail.mover:
        _escolherPasta(u);
      case AcaoEmail.spam:
        _mover(u, '@spam');
      case AcaoEmail.naoSpam:
        _mover(u, '@entrada');
      case AcaoEmail.excluir:
        _mover(u, '@lixeira');
      case AcaoEmail.naoLida:
        _fecharMsg();
        _marcarLida(u, false);
      case AcaoEmail.estrela:
        _estrela(m);
      case AcaoEmail.fechar:
        _fecharMsg();
    }
  }

  Future<void> _mostrarImagens(bool sempre) async {
    final m = _msg;
    if (m == null) return;
    try {
      if (sempre) await _api.imagensSempre(m.de.email, true);
      await _abrirMsg(m.uid, imagens: true);
    } catch (e) {
      _falha(e);
    }
  }

  /* --------------------------- escrever --------------------------- */

  /// Abrir outro com um em andamento: o que estava aberto vai para Rascunhos antes.
  Future<void> _escrever(Future<CartaInicial> Function(EmailApi a) criar) async {
    if (_preparando || _cfg == null) return;
    final e = _chave.currentState;
    if (_carta != null && e != null) {
      try {
        final guardou = e.sujo && e.temAlgo;
        await e.guardar();
        if (guardou && mounted) avisar(context, 'O e-mail que você escrevia está em Rascunhos.');
      } catch (x) {
        if (!mounted) return;
        setState(() => _escrevendo = true);
        return _falha(x);
      }
    }
    if (!mounted) return;
    setState(() => _preparando = true);
    try {
      final a = EmailApi(c.api)..caixa = _api.caixa;
      final carta = await criar(a);
      if (!mounted) return;
      _carta = carta;
      _apiCarta = a;
      _cfgCarta = _cfg;
      _cartaEm = DateTime.now().millisecondsSinceEpoch;
      _chave = GlobalKey();
      _escrevendo = true;
    } catch (x) {
      _falha(x);
    }
    _preparando = false;
    _pinta();
  }

  void _novo([String mailto = '']) => _escrever((_) async => mailto.isEmpty ? CartaInicial() : CartaInicial.mailto(mailto));
  void _responder(String modo, int uid) => _escrever((a) => a.carta(modo, _pasta, uid));
  void _reabrir(int uid) => _escrever((a) => a.carta('rascunho', _pasta, uid));

  void _fechouCarta(bool recarregar) {
    _carta = null;
    _apiCarta = null;
    _escrevendo = false;
    _pinta();
    if (recarregar) _mudaramPastas();
  }

  void _mudaramPastas() {
    if (!mounted) return;
    unawaited(_carregarPastas().catchError((_) {}));
    unawaited(_carregar(false));
  }

  /// O e-mail que ficou neste computador porque a tela morreu antes de salvar.
  Map? get _perdido {
    final m = c.arm.prefs[prefRecuperar];
    return m is Map && m['uid'] == c.meuId && c.meuId > 0 ? m : null;
  }

  Future<void> _recuperar(bool abrir) async {
    final m = _perdido;
    if (m == null) return;
    if (!abrir) {
      if (!await perguntar(context, 'Descartar o texto que não foi salvo?', sim: 'Descartar', perigo: true)) return;
      c.arm.definir(prefRecuperar, null);
      return _pinta();
    }
    final cx = (m['caixa'] as num?)?.toInt() ?? 0;
    if (cx != _api.caixa && (_cfg?.caixas.any((x) => x.id == cx) ?? false)) await _abrirCaixa(cx);
    String s(String k) => (m[k] ?? '').toString();
    await _escrever((_) async => CartaInicial(para: s('para'), cc: s('cc'), cco: s('cco'), assunto: s('assunto'), html: s('html')));
    if (_carta != null) {
      c.arm.definir(prefRecuperar, null);
      // Ainda não está em Rascunhos: conta como não salvo.
      WidgetsBinding.instance.addPostFrameCallback((_) => _chave.currentState?.marcarNaoSalvo());
    }
    _pinta();
  }

  Future<void> _ajustes() async {
    try {
      final (a, r, av) = await _api.ajustes();
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => AjustesEmail(_api, _cfg!, a, r, av, aoMudarAssinatura: () => _chave.currentState?.assinaturaMudou()));
    } catch (e) {
      _falha(e);
    }
  }

  /* --------------------------- tela --------------------------- */

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (_cfg == null) {
      return Center(
        child: _erroAbrir.isEmpty
            ? const CircularProgressIndicator()
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Vazio(Icons.mail_outline_rounded, _erroAbrir),
                OutlinedButton(onPressed: () => _abrirCaixa(0), child: const Text('Tentar de novo')),
              ]),
      );
    }
    return LayoutBuilder(builder: (_, cons) {
      final curto = cons.maxWidth < 1180;
      final linha = BorderSide(color: p.cardBorder);
      return Container(
        color: p.card,
        child: Column(children: [
          _alto(curto),
          if (_perdido != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: FaixaAviso(Icons.history_rounded, 'Há um e-mail que não foi salvo: ${(_perdido!['assunto'] ?? '').toString().isEmpty ? 'sem assunto' : _perdido!['assunto']}.', acoes: [
                TextButton(onPressed: () => _recuperar(true), child: const Text('Abrir')),
                TextButton(onPressed: () => _recuperar(false), child: const Text('Descartar')),
              ]),
            ),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: curto ? 60 : 212, decoration: BoxDecoration(border: Border(right: linha)), child: _colunaPastas(curto)),
              Container(width: curto ? 320 : 368, decoration: BoxDecoration(border: Border(right: linha)), child: _colunaLista()),
              Expanded(child: _direita()),
            ]),
          ),
        ]),
      );
    });
  }

  Widget _alto(bool curto) {
    final p = context.pal, cfg = _cfg!;
    final outros = _filtro.keys.any((k) => k != 'q');
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.cardBorder))),
      child: Row(children: [
        FilledButton.icon(onPressed: _preparando ? null : _novo, icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Escrever')),
        const SizedBox(width: 14),
        if (cfg.caixas.length > 1)
          PopupMenuButton<int>(
            tooltip: 'Trocar de caixa',
            position: PopupMenuPosition.under,
            onSelected: (v) => v == _api.caixa ? null : unawaited(_abrirCaixa(v)),
            itemBuilder: (_) => [
              for (final x in cfg.caixas)
                PopupMenuItem(
                  value: x.id,
                  child: Row(children: [
                    Icon(x.compartilhada ? Icons.group_outlined : Icons.person_outline_rounded, size: 19, color: p.muted),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(x.nome.isEmpty ? x.endereco : x.nome), Text(x.endereco, style: TextStyle(color: p.muted, fontSize: 12.5))])),
                    if (x.id == _api.caixa) Icon(Icons.check_rounded, size: 18, color: p.primary),
                  ]),
                ),
            ],
            child: Container(
              constraints: const BoxConstraints(maxWidth: 260),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: p.cardBorder)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(cfg.atual.endereco, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
                const Icon(Icons.expand_more_rounded, size: 18),
              ]),
            ),
          )
        else
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text(cfg.atual.endereco, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 13.5))),
        const Spacer(),
        SizedBox(
          width: curto ? 270 : 340,
          child: TextField(
            controller: _busca,
            onSubmitted: (_) => _buscar(),
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Buscar nesta pasta',
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              prefixIconConstraints: const BoxConstraints(minWidth: 38),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              suffixIcon: _filtro.containsKey('q')
                  ? BotaoIcone(Icons.close_rounded, 'Limpar a busca', () {
                      _busca.clear();
                      _buscar();
                    }, tam: 17)
                  : null,
            ),
          ),
        ),
        const SizedBox(width: 4),
        BotaoIcone(Icons.tune_rounded, 'Mais filtros', _maisFiltros, ligado: outros),
        BotaoIcone(Icons.settings_outlined, 'Ajustes do e-mail', _ajustes),
      ]),
    );
  }

  Widget _colunaPastas(bool curto) {
    final p = context.pal;
    Widget item(PastaEmail x) {
      final on = x.nome == _pasta, n = x.numero;
      final negrito = on || (n > 0 && x.papel != 'rascunhos');
      final linha = Material(
        color: on ? p.primary.withValues(alpha: .11) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: x.abre ? () => _abrirPasta(x.nome) : null,
          child: SizedBox(
            height: 36,
            child: curto
                ? Stack(alignment: Alignment.center, children: [
                    Icon(iconePasta(x.papel), size: 20, color: on ? p.primary : p.text.withValues(alpha: .75)),
                    if (n > 0 && x.papel != 'rascunhos') Positioned(top: 1, right: 1, child: Selo(n)),
                  ])
                : Padding(
                    padding: EdgeInsets.only(left: 10.0 + x.nivel * 14, right: 4),
                    child: Row(children: [
                      Icon(iconePasta(x.papel), size: 19, color: on ? p.primary : p.text.withValues(alpha: .7)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(x.rotulo, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: negrito ? FontWeight.w700 : FontWeight.w500, color: on ? p.primary : p.text))),
                      if (n > 0)
                        Padding(padding: const EdgeInsets.only(right: 6), child: Text(n > 999 ? '999+' : '$n', style: TextStyle(fontSize: 12.5, fontWeight: negrito ? FontWeight.w700 : FontWeight.w500, color: on ? p.primary : p.muted))),
                      if (x.papel.isEmpty && x.abre)
                        PopupMenuButton<String>(
                          tooltip: 'Opções da pasta ${x.rotulo}',
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.more_vert_rounded, size: 17, color: p.muted),
                          style: IconButton.styleFrom(minimumSize: const Size(26, 26), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                          onSelected: (v) => _opcaoPasta(x, v),
                          itemBuilder: (_) => const [PopupMenuItem(value: 'renomear', child: Text('Mudar o nome')), PopupMenuItem(value: 'excluir', child: Text('Excluir a pasta'))],
                        ),
                    ]),
                  ),
          ),
        ),
      );
      return Padding(padding: const EdgeInsets.only(bottom: 2), child: curto ? Tooltip(message: n > 0 ? '${x.rotulo} ($n)' : x.rotulo, child: linha) : linha);
    }

    final e = _espaco;
    final cheio = e != null && e.parte >= .9;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(8, 10, 8, 10), children: [
          if (_pastas.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
          else ...[
            // Uma pasta que não abre só aparece se houver outra dentro dela.
            for (final x in _pastas)
              if (x.abre || _pastas.any((y) => y.nome.startsWith('${x.nome}/'))) item(x),
            const SizedBox(height: 4),
            curto
                ? BotaoIcone(Icons.create_new_folder_outlined, 'Nova pasta', _novaPasta)
                : Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _novaPasta, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Nova pasta'))),
          ],
        ]),
      ),
      if (e != null)
        Tooltip(
          message: '${tamanhoEmail(e.usado)} de ${tamanhoEmail(e.total)}',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: e.parte, minHeight: 4, color: cheio ? p.danger : p.primary, backgroundColor: p.cardBorder)),
              if (!curto)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${tamanhoEmail(e.usado)} de ${tamanhoEmail(e.total)}${cheio ? '. Quase cheia: esvazie a Lixeira.' : ''}', style: TextStyle(fontSize: 12.5, color: cheio ? p.danger : p.muted)),
                ),
            ]),
          ),
        ),
    ]);
  }

  Widget _colunaLista() {
    final p = context.pal;
    final titulo = _daPasta(_pasta)?.rotulo ?? (_papel == 'entrada' ? 'Entrada' : _pasta);
    final n = _sel.length;
    final Widget cabeca;
    if (n > 0) {
      final u = _sel.toList();
      cabeca = Row(children: [
        Checkbox(tristate: true, value: n == _itens.length ? true : null, visualDensity: VisualDensity.compact, onChanged: (_) => setState(() => n == _itens.length ? _sel.clear() : _sel.addAll(_itens.map((m) => m.uid)))),
        Text('$n', style: const TextStyle(fontWeight: FontWeight.w700)),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(children: [
              BotaoIcone(Icons.drafts_outlined, 'Marcar como lida', () => _marcarLida(u, true)),
              BotaoIcone(Icons.mark_email_unread_outlined, 'Marcar como não lida', () => _marcarLida(u, false)),
              if (_papel != 'arquivo') BotaoIcone(Icons.archive_outlined, 'Arquivar', () => _mover(u, '@arquivo')),
              BotaoIcone(Icons.drive_file_move_outlined, 'Mover para…', () => _escolherPasta(u)),
              if (!const {'spam', 'enviados', 'rascunhos'}.contains(_papel)) BotaoIcone(Icons.report_gmailerrorred_outlined, 'É spam', () => _mover(u, '@spam')),
              BotaoIcone(Icons.delete_outline_rounded, 'Excluir', () => _mover(u, '@lixeira')),
            ]),
          ),
        ),
        BotaoIcone(Icons.close_rounded, 'Tirar a seleção', () => setState(_sel.clear), tam: 18),
      ]);
    } else {
      cabeca = Row(children: [
        Expanded(child: Text(titulo, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
        _girando
            ? const Padding(padding: EdgeInsets.all(9), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
            : BotaoIcone(Icons.refresh_rounded, 'Atualizar', () async {
                setState(() => _girando = true);
                try {
                  await Future.wait([_carregar(_itens.isEmpty), _carregarPastas()]);
                } catch (e) {
                  _falha(e);
                }
                _girando = false;
                _pinta();
              }),
      ]);
    }

    Widget pilula(String chave, String rotulo) {
      final on = _ver == chave;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(rotulo),
          selected: on,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          labelStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: on ? tintaSobre(p.primary) : p.text),
          selectedColor: p.primary,
          backgroundColor: p.surface,
          side: BorderSide(color: on ? p.primary : p.cardBorder),
          shape: const StadiumBorder(),
          onSelected: (_) {
            _ver = chave;
            _pagina = 1;
            _sel.clear();
            unawaited(_carregar(true));
          },
        ),
      );
    }

    final esvazia = (_papel == 'lixeira' || _papel == 'spam') && _total > 0 && !_filtrando;
    return Column(children: [
      Container(height: 48, padding: EdgeInsets.only(left: n > 0 ? 6 : 16, right: 6), alignment: Alignment.center, child: cabeca),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 8, 8),
        child: Row(children: [pilula('', 'Todas'), pilula('novas', 'Não lidas'), pilula('estrela', 'Com estrela')]),
      ),
      if (esvazia)
        Container(
          width: double.infinity,
          color: p.surface,
          padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
          child: Row(children: [
            Expanded(child: Text(_papel == 'lixeira' ? 'O que você excluiu fica aqui até esvaziar.' : 'Mensagens suspeitas. Confira antes de apagar.', style: TextStyle(fontSize: 12.5, color: p.muted))),
            TextButton(onPressed: _esvaziar, child: Text(_papel == 'lixeira' ? 'Esvaziar' : 'Apagar tudo')),
          ]),
        ),
      const Divider(height: 1),
      Expanded(child: _mensagens()),
      if (_total > 0 && !_carregando) _rodapeLista(),
    ]);
  }

  Widget _mensagens() {
    if (_carregando) return const _Esperando();
    if (_erroLista.isNotEmpty || _itens.isEmpty) {
      final t = _erroLista.isNotEmpty ? _erroLista : (_filtrando ? 'Nenhuma mensagem encontrada.' : (_papel == 'entrada' ? 'Nada na Entrada. Tudo em dia.' : 'Esta pasta está vazia.'));
      return ListView(padding: const EdgeInsets.all(20), children: [
        Vazio(_erroLista.isNotEmpty ? Icons.cloud_off_rounded : Icons.inbox_outlined, t),
        if (_erroLista.isNotEmpty)
          Center(child: OutlinedButton(onPressed: () => _carregar(true), child: const Text('Tentar de novo')))
        else if (_filtrando)
          Center(child: OutlinedButton(onPressed: _limparFiltro, child: const Text('Mostrar todas'))),
      ]);
    }
    final saida = _papel == 'enviados' || _papel == 'rascunhos';
    return ListView.builder(
      controller: _rolagem,
      itemCount: _itens.length,
      itemBuilder: (_, i) {
        final m = _itens[i];
        return _Linha(
          m,
          key: ValueKey(m.uid),
          saida: saida,
          aberta: m.uid == _uid && !_escrevendo,
          escolhida: _sel.contains(m.uid),
          comSelecao: _sel.isNotEmpty,
          aoAbrir: () => _papel == 'rascunhos' ? _reabrir(m.uid) : _abrirMsg(m.uid),
          aoEscolher: (v) => _selecionar(m.uid, v),
          aoEstrela: () => _estrela(m),
        );
      },
    );
  }

  static String _milhar(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '.');

  Widget _rodapeLista() {
    final p = context.pal;
    final de = (_pagina - 1) * 50 + 1, ate = de + _itens.length - 1;
    void vai(int d) {
      _pagina += d;
      _sel.clear();
      unawaited(_carregar(true));
    }

    return Container(
      height: 42,
      padding: const EdgeInsets.only(left: 16, right: 6),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.cardBorder))),
      child: Row(children: [
        Expanded(child: Text('${_milhar(de)} a ${_milhar(ate)} de ${_milhar(_total)}', style: TextStyle(fontSize: 12.5, color: p.muted))),
        if (_paginas > 1) ...[
          BotaoIcone(Icons.chevron_left_rounded, 'Mais novas', _pagina > 1 ? () => vai(-1) : null),
          BotaoIcone(Icons.chevron_right_rounded, 'Mais antigas', _pagina < _paginas ? () => vai(1) : null),
        ],
      ]),
    );
  }

  Widget _direita() {
    final p = context.pal, m = _msg;
    final Widget fundo;
    if (m != null && m.uid == _uid) {
      fundo = LeituraEmail(_api, _cfg!, m, key: ValueKey('$_pasta-${m.uid}'), papel: _papel, pasta: _pasta, aoAgir: _agir, aoEscrever: _novo, aoMostrarImagens: _mostrarImagens);
    } else if (_uid > 0 && _erroMsg.isNotEmpty) {
      fundo = Center(child: Vazio(Icons.error_outline_rounded, _erroMsg));
    } else if (_uid > 0) {
      fundo = const Center(child: CircularProgressIndicator());
    } else {
      fundo = Center(child: Vazio(Icons.mail_outline_rounded, 'Escolha uma mensagem para ler.'));
    }
    final carta = _carta;
    return Column(children: [
      Expanded(
        child: Stack(children: [
          Positioned.fill(child: Offstage(offstage: _escrevendo, child: fundo)),
          if (carta != null)
            Positioned.fill(
              child: Offstage(
                offstage: !_escrevendo,
                child: TickerMode(
                  enabled: _escrevendo,
                  child: EscreverEmail(c, _apiCarta!, _cfgCarta!, carta,
                      key: _chave, aoMinimizar: () => setState(() => _escrevendo = false), aoFechar: _fechouCarta, aoMudarPastas: _mudaramPastas, aoEscrever: _novo),
                ),
              ),
            ),
          if (_preparando) const Positioned.fill(child: ColoredBox(color: Color(0x22000000), child: Center(child: CircularProgressIndicator()))),
        ]),
      ),
      if (carta != null && !_escrevendo)
        Material(
          color: p.primary,
          child: InkWell(
            onTap: () {
              setState(() => _escrevendo = true);
              _chave.currentState?.focar();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              child: Row(children: [
                Icon(Icons.edit_outlined, size: 18, color: tintaSobre(p.primary)),
                const SizedBox(width: 10),
                Expanded(child: Text('Continuar escrevendo: ${_chave.currentState?.nome ?? 'sem assunto'}', overflow: TextOverflow.ellipsis, style: TextStyle(color: tintaSobre(p.primary), fontWeight: FontWeight.w600))),
                Icon(Icons.expand_less_rounded, color: tintaSobre(p.primary)),
              ]),
            ),
          ),
        ),
    ]);
  }
}

/// Uma mensagem na lista.
class _Linha extends StatefulWidget {
  final ItemEmail m;
  final bool saida, aberta, escolhida, comSelecao;
  final VoidCallback aoAbrir, aoEstrela;
  final ValueChanged<bool> aoEscolher;
  const _Linha(this.m, {super.key, required this.saida, required this.aberta, required this.escolhida, required this.comSelecao, required this.aoAbrir, required this.aoEscolher, required this.aoEstrela});
  @override
  State<_Linha> createState() => _LinhaState();
}

class _LinhaState extends State<_Linha> {
  bool _sobre = false;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, m = widget.m;
    final nova = !m.lida, quem = m.quem(widget.saida), por = m.por;
    final fundo = widget.escolhida
        ? p.primary.withValues(alpha: .16)
        : widget.aberta
            ? p.primary.withValues(alpha: .10)
            : (_sobre ? p.surface : Colors.transparent);
    final mudo = TextStyle(fontSize: 12.5, color: p.muted);
    return Semantics(
      label: nova ? 'Não lida' : null,
      child: MouseRegion(
        onEnter: (_) => setState(() => _sobre = true),
        onExit: (_) => setState(() => _sobre = false),
        child: Material(
          color: fundo,
          child: InkWell(
            onTap: widget.aoAbrir,
            hoverColor: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.cardBorder), left: BorderSide(color: nova ? p.primary : Colors.transparent, width: 3))),
              padding: const EdgeInsets.fromLTRB(7, 9, 4, 9),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 38,
                  height: 38,
                  child: _sobre || widget.comSelecao
                      ? Checkbox(value: widget.escolhida, visualDensity: VisualDensity.compact, onChanged: (v) => widget.aoEscolher(v ?? false), semanticLabel: 'Selecionar a mensagem de $quem')
                      : Center(child: Avatar(nome: iniciaisDe(quem), tam: 32)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('${widget.saida ? 'Para ' : ''}$quem', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: nova ? FontWeight.w700 : FontWeight.w500))),
                      const SizedBox(width: 8),
                      Text(quandoEmail(m.quando), style: TextStyle(fontSize: 12, color: nova ? p.primary : p.muted, fontWeight: nova ? FontWeight.w700 : null)),
                    ]),
                    const SizedBox(height: 2),
                    Row(children: [
                      if (m.respondida || m.encaminhada)
                        Padding(padding: const EdgeInsets.only(right: 4), child: Icon(m.respondida ? Icons.reply_rounded : Icons.forward_rounded, size: 15, color: p.muted, semanticLabel: m.respondida ? 'Respondida' : 'Encaminhada')),
                      Expanded(child: Text(m.assunto.isEmpty ? '(sem assunto)' : m.assunto, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: nova ? FontWeight.w600 : FontWeight.w400))),
                      if (m.anexo) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.attach_file_rounded, size: 15, color: p.muted, semanticLabel: 'Com anexo')),
                    ]),
                    if (por != null)
                      Text('Respondida por ${por.nome}, ${quandoEmail(por.quando)}', overflow: TextOverflow.ellipsis, style: mudo.copyWith(color: p.primary, fontWeight: FontWeight.w600))
                    else if (m.previa.isNotEmpty)
                      Text(m.previa, overflow: TextOverflow.ellipsis, style: mudo),
                  ]),
                ),
                BotaoIcone(m.estrela ? Icons.star_rounded : Icons.star_border_rounded, m.estrela ? 'Tirar a estrela' : 'Pôr estrela', widget.aoEstrela,
                    tam: 18, cor: m.estrela ? const Color(0xFFD98A00) : p.muted.withValues(alpha: _sobre ? 1 : .55)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Esperando extends StatelessWidget {
  const _Esperando();
  @override
  Widget build(BuildContext context) {
    final cor = context.pal.cardBorder;
    Widget b(double w, double h) => Container(width: w, height: h, margin: const EdgeInsets.only(bottom: 7), decoration: BoxDecoration(color: cor, borderRadius: BorderRadius.circular(5)));
    return ListView(physics: const NeverScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(14, 14, 14, 0), children: [
      for (var i = 0; i < 7; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 32, height: 32, decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [b(130.0 + (i % 3) * 24, 11), b(double.infinity, 11), b(180, 9)])),
          ]),
        ),
    ]);
  }
}

/// Os filtros além do texto da busca.
class _Filtros extends StatefulWidget {
  final Map<String, Object?> f;
  const _Filtros(this.f);
  @override
  State<_Filtros> createState() => _FiltrosState();
}

class _FiltrosState extends State<_Filtros> {
  String _v(String k) => (widget.f[k] ?? '').toString();
  late final _de = TextEditingController(text: _v('de')), _para = TextEditingController(text: _v('para')), _assunto = TextEditingController(text: _v('assunto'));
  late String _desde = _v('desde'), _ate = _v('ate');
  late bool _anexo = widget.f['anexo'] == true;

  @override
  void dispose() {
    _de.dispose();
    _para.dispose();
    _assunto.dispose();
    super.dispose();
  }

  void _pronto() {
    final m = <String, Object?>{'de': _de.text.trim(), 'para': _para.text.trim(), 'assunto': _assunto.text.trim(), 'desde': _desde, 'ate': _ate}..removeWhere((_, v) => v == '');
    if (_anexo) m['anexo'] = true;
    Navigator.pop(context, m);
  }

  @override
  Widget build(BuildContext context) {
    Widget t(TextEditingController c, String r, {bool foco = false}) => TextField(controller: c, autofocus: foco, maxLength: 150, onSubmitted: (_) => _pronto(), decoration: InputDecoration(labelText: r, counterText: ''));
    return AlertDialog(
      title: const Text('Filtrar mensagens'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 4),
          Row(children: [Expanded(child: t(_de, 'Quem mandou', foco: true)), const SizedBox(width: 12), Expanded(child: t(_para, 'Para quem foi'))]),
          const SizedBox(height: 12),
          t(_assunto, 'Assunto'),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: CampoData('De', _desde, (v) => setState(() => _desde = v))),
            const SizedBox(width: 12),
            Expanded(child: CampoData('Até', _ate, (v) => setState(() => _ate = v))),
          ]),
          CheckboxListTile(value: _anexo, onChanged: (v) => setState(() => _anexo = v ?? false), title: const Text('Só com anexo'), dense: true, contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, <String, Object?>{}), child: const Text('Limpar')),
        FilledButton(onPressed: _pronto, child: const Text('Buscar')),
      ],
    );
  }
}
