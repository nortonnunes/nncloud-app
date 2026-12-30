// O webmail do app: os dados e as chamadas de `/v1/callapp/email/*`.
//
// ⚠️ São as MESMAS regras do webmail do site (os controllers da API herdam os de lá):
// quem abre qual caixa, a limpeza da mensagem, o envio que não sai duas vezes. O app só
// desenha. Os endereços que vêm nas respostas (`/email/arquivo?…`, `/email/imagem?…`) são
// os do site: `caminho()` põe o prefixo, e o token vai no cabeçalho.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../api/cliente.dart';

const prefixoEmail = '/v1/callapp';

int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String _s(Object? v) => (v ?? '').toString();
bool _b(Object? v) => v == true || v == 1 || v == '1';
List<T> _l<T>(Object? v, T Function(Map m) f) => [for (final x in (v is List ? v : const [])) if (x is Map) f(x)];

class PessoaEmail {
  final String nome, email;
  const PessoaEmail(this.nome, this.email);
  factory PessoaEmail.de(Map m) => PessoaEmail(_s(m['nome']).trim(), _s(m['email']).trim());

  /// O nome; sem nome, o endereço.
  String get curto => nome.isNotEmpty ? nome : (email.isNotEmpty ? email : '(sem remetente)');
  String get inteiro => nome.isNotEmpty && nome != email ? '$nome <$email>' : email;

  /// Como vai no campo Para (nome com pontuação entre aspas).
  String get campo {
    if (nome.isEmpty || nome == email) return email;
    final n = RegExp(r'[,;<>()@:"]').hasMatch(nome) ? '"${nome.replaceAll(RegExp(r'["\\]'), '')}"' : nome;
    return '$n <$email>';
  }
}

class CaixaEmail {
  final int id;
  final String nome, endereco;
  final bool compartilhada;
  const CaixaEmail(this.id, this.nome, this.endereco, this.compartilhada);
  factory CaixaEmail.de(Map m) => CaixaEmail(_i(m['id']), _s(m['nome']), _s(m['endereco']), _b(m['compartilhada']));
}

class AssinaturaEmail {
  final String html, texto;
  final bool auto;
  const AssinaturaEmail(this.html, this.texto, this.auto);
  factory AssinaturaEmail.de(Object? v) {
    final m = v is Map ? v : const {};
    return AssinaturaEmail(_s(m['html']), _s(m['texto']), _b(m['auto']));
  }
}

/// O que a tela precisa ao abrir uma caixa.
class ConfigEmail {
  final int caixa;
  final List<CaixaEmail> caixas;
  final int maxTotal, maxQtd;
  final bool ia;
  bool aviso;
  AssinaturaEmail assinatura;
  ConfigEmail(this.caixa, this.caixas, this.maxTotal, this.maxQtd, this.ia, this.aviso, this.assinatura);
  factory ConfigEmail.de(Map m) => ConfigEmail(_i(m['caixa']), _l(m['caixas'], CaixaEmail.de), _i(m['total']), max(1, _i(m['qtd'])), _b(m['ia']), _b(m['aviso']),
      AssinaturaEmail.de(m['assinatura']));

  CaixaEmail get atual => caixas.firstWhere((c) => c.id == caixa, orElse: () => caixas.first);
}

class PastaEmail {
  final String nome, rotulo, papel;
  final int nivel, total;
  int novas;
  final bool abre;
  PastaEmail(this.nome, this.rotulo, this.papel, this.nivel, this.total, this.novas, this.abre);
  factory PastaEmail.de(Map m) => PastaEmail(_s(m['nome']), _s(m['rotulo']), _s(m['papel']), _i(m['nivel']), _i(m['total']), _i(m['novas']), _b(m['abre']));

  /// O número ao lado do nome: rascunhos contam todos, as outras só as não lidas.
  int get numero => papel == 'rascunhos' ? total : novas;
}

class EspacoEmail {
  final int usado, total;
  const EspacoEmail(this.usado, this.total);
  double get parte => total <= 0 ? 0 : (usado / total).clamp(0, 1).toDouble();
}

class RespondidaPor {
  final String nome;
  final int quando;
  const RespondidaPor(this.nome, this.quando);
  static RespondidaPor? de(Object? v) => v is Map ? RespondidaPor(_s(v['nome']), _i(v['quando'])) : null;
}

class ItemEmail {
  final int uid, quando, mais;
  final String assunto, previa;
  final PessoaEmail de;
  final List<PessoaEmail> para;
  final bool anexo, respondida, encaminhada, rascunho;
  bool lida, estrela;
  RespondidaPor? por;
  ItemEmail({required this.uid, required this.quando, required this.mais, required this.assunto, required this.previa, required this.de, required this.para,
      required this.anexo, required this.respondida, required this.encaminhada, required this.rascunho, required this.lida, required this.estrela, this.por});
  factory ItemEmail.de_(Map m) => ItemEmail(
        uid: _i(m['uid']), quando: _i(m['quando']), mais: _i(m['mais']), assunto: _s(m['assunto']), previa: _s(m['previa']),
        de: PessoaEmail.de(m['de'] is Map ? m['de'] as Map : const {}), para: _l(m['para'], PessoaEmail.de),
        anexo: _b(m['anexo']), respondida: _b(m['respondida']), encaminhada: _b(m['encaminhada']), rascunho: _b(m['rascunho']),
        lida: _b(m['lida']), estrela: _b(m['estrela']), por: RespondidaPor.de(m['por']),
      );

  /// Quem aparece na lista: nas pastas de saída, para quem foi.
  String quem(bool saida) {
    if (!saida) return de.curto;
    if (para.isEmpty) return '(sem destinatário)';
    return para.map((p) => p.curto).join(', ') + (mais > 0 ? ' e mais $mais' : '');
  }
}

class PaginaEmail {
  final String papel;
  final List<ItemEmail> itens;
  final int total, pagina, paginas;
  const PaginaEmail(this.papel, this.itens, this.total, this.pagina, this.paginas);
  factory PaginaEmail.de(Map m) => PaginaEmail(_s(m['papel']), _l(m['itens'], ItemEmail.de_), _i(m['total']), max(1, _i(m['pagina'])), max(1, _i(m['paginas'])));
}

class AnexoEmail {
  final String nome, mime, url;
  final String? ver;
  final int tamanho;
  final bool imagem;
  const AnexoEmail(this.nome, this.mime, this.tamanho, this.url, this.ver, this.imagem);
  factory AnexoEmail.de(Map m) => AnexoEmail(_s(m['nome']), _s(m['mime']), _i(m['tamanho']), _s(m['url']), m['ver'] == null ? null : _s(m['ver']), _b(m['imagem']));
}

class MensagemEmail extends ItemEmail {
  final List<PessoaEmail> cc, cco, todos, responder;
  final String html, css;
  final bool cortado, sempre, lista;
  final int bloqueadas;
  final List<AnexoEmail> anexos;
  MensagemEmail._(ItemEmail i, Map m)
      : cc = _l(m['cc'], PessoaEmail.de),
        cco = _l(m['cco'], PessoaEmail.de),
        todos = _l(m['todos'], PessoaEmail.de),
        responder = _l(m['responder'], PessoaEmail.de),
        html = _s(m['html']),
        css = _s(m['css']),
        cortado = _b(m['cortado']),
        sempre = _b(m['sempre']),
        lista = _b(m['lista']),
        bloqueadas = _i(m['bloqueadas']),
        anexos = _l(m['anexos'], AnexoEmail.de),
        super(uid: i.uid, quando: i.quando, mais: i.mais, assunto: i.assunto, previa: i.previa, de: i.de, para: i.para, anexo: i.anexo, respondida: i.respondida,
            encaminhada: i.encaminhada, rascunho: i.rascunho, lida: i.lida, estrela: i.estrela, por: i.por);
  factory MensagemEmail.de_(Map m) => MensagemEmail._(ItemEmail.de_(m), m);

  /// Há mais alguém além de quem mandou e de mim?
  bool get paraVarios => todos.length + cc.length > 1;
}

/// Um anexo que já está no servidor, esperando o envio.
class AnexoPronto {
  final String token, nome;
  final int tamanho;
  const AnexoPronto(this.token, this.nome, this.tamanho);
  factory AnexoPronto.de(Map m) => AnexoPronto(_s(m['token']), _s(m['nome']), _i(m['tamanho']));
}

/// O que abre a tela de escrever: em branco, resposta, encaminhamento ou rascunho.
class CartaInicial {
  final String envio, modo, pasta, para, cc, cco, assunto, html;
  final int uid;
  final bool? assinatura;
  final bool incluir, doRascunho;
  final List<AnexoPronto> anexos;
  CartaInicial({String? envio, this.modo = 'novo', this.pasta = '', this.uid = 0, this.para = '', this.cc = '', this.cco = '', this.assunto = '', this.html = '',
      this.assinatura, this.incluir = false, this.doRascunho = false, this.anexos = const []})
      : envio = envio != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(envio) ? envio : novoEnvio();

  /// A carta que o servidor preparou (resposta, encaminhamento ou rascunho).
  factory CartaInicial.de(Map m, {required String modo, required String pasta, required int uid}) {
    final rasc = modo == 'rascunho';
    return CartaInicial(
      envio: _s(m['envio']), modo: rasc ? (_s(m['modo']).isEmpty ? 'novo' : _s(m['modo'])) : modo, pasta: rasc ? _s(m['pasta']) : pasta, uid: rasc ? _i(m['uid']) : uid,
      para: _s(m['para']), cc: _s(m['cc']), cco: _s(m['cco']), assunto: _s(m['assunto']), html: _s(m['html']),
      assinatura: rasc ? _b(m['assinatura']) : null, incluir: rasc ? _b(m['incluir']) : true, doRascunho: rasc, anexos: _l(m['anexos'], AnexoPronto.de),
    );
  }

  /// O endereço `mailto:` clicado numa mensagem.
  factory CartaInicial.mailto(String h) {
    final m = RegExp(r'^(?:mailto:)?([^?]*)\??(.*)$', caseSensitive: false, dotAll: true).firstMatch(h.trim());
    Map<String, String> q = const {};
    try {
      q = Uri.splitQueryString(m?.group(2) ?? '').map((k, v) => MapEntry(k.toLowerCase(), v));
    } catch (_) {}
    var para = m?.group(1) ?? '';
    try {
      para = Uri.decodeComponent(para);
    } catch (_) {}
    final corpo = (q['body'] ?? '');
    return CartaInicial(para: para, cc: q['cc'] ?? '', cco: q['bcc'] ?? '', assunto: _corta(q['subject'] ?? '', 500),
        html: _corta(corpo, 5000).split(RegExp(r'\r?\n')).map(const HtmlEscape().convert).join('<br>'));
  }

  static String _corta(String s, int n) => s.length > n ? s.substring(0, n) : s;
}

/// O número do envio: é ele que faz o servidor não mandar duas vezes.
String novoEnvio() {
  final r = Random.secure();
  return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

class AusenciaEmail {
  bool ativa;
  String inicio, fim, assunto, texto, por;
  AusenciaEmail(this.ativa, this.inicio, this.fim, this.assunto, this.texto, this.por);
  factory AusenciaEmail.de(Object? v) {
    final m = v is Map ? v : const {};
    return AusenciaEmail(_b(m['ativa']), _s(m['inicio']), _s(m['fim']), _s(m['assunto']), _s(m['texto']), _s(m['por']));
  }
}

class EmailApi {
  final Api api;
  EmailApi(this.api);

  /// A caixa aberta (o servidor confere a cada pedido se ela é desta pessoa).
  int caixa = 0;

  static const _demora = Duration(seconds: 60);

  /// Endereço do site (`/email/…`) → o da API do app.
  static String caminho(String url) => url.startsWith('/email') ? '$prefixoEmail$url' : url;

  Map<String, String> _campos(Map<String, Object?> d) => {
        'caixa': '$caixa',
        for (final e in d.entries)
          if (e.value != null) e.key: e.value is bool ? (e.value as bool ? '1' : '0') : '${e.value}',
      };

  Future<Map> _busca(String rota, [Map<String, Object?> q = const {}]) async {
    final p = <String, String>{'caixa': '$caixa'};
    q.forEach((k, v) {
      if (v == null || v == false || '$v'.isEmpty) return;
      p[k] = v == true ? '1' : '$v';
    });
    final r = await api.get('$prefixoEmail/email$rota', q: p, tempo: _demora);
    return r is Map ? r : const {};
  }

  Future<Map> _manda(String rota, Map<String, Object?> d, {Duration tempo = _demora}) async {
    final r = await api.formulario('$prefixoEmail/email$rota', _campos(d), tempo: tempo);
    return r is Map ? r : const {};
  }

  Future<ConfigEmail> abrir([int? qual]) async {
    final r = await api.get('$prefixoEmail/email', q: {if ((qual ?? 0) > 0) 'caixa': '$qual'}, tempo: _demora) as Map;
    final c = ConfigEmail.de(r);
    caixa = c.caixa;
    return c;
  }

  Future<(List<PastaEmail>, EspacoEmail?)> pastas() async {
    final r = await _busca('/pastas');
    final e = r['espaco'];
    return (_l(r['pastas'], PastaEmail.de), e is Map && _i(e['total']) > 0 ? EspacoEmail(_i(e['usado']), _i(e['total'])) : null);
  }

  Future<PaginaEmail> mensagens(String pasta, {int pagina = 1, Map<String, Object?> filtro = const {}}) async =>
      PaginaEmail.de(await _busca('/mensagens', {'pasta': pasta, 'pagina': pagina, ...filtro}));

  Future<MensagemEmail> mensagem(String pasta, int uid, {bool imagens = false, bool ler = true}) async {
    final r = await _busca('/mensagem', {'pasta': pasta, 'uid': uid, 'imagens': imagens, if (!ler) 'ler': '0'});
    return MensagemEmail.de_(r['m'] as Map);
  }

  Future<CartaInicial> carta(String modo, String pasta, int uid) async {
    final r = await _busca('/escrever', {'modo': modo, 'pasta': pasta, 'uid': uid});
    return CartaInicial.de(r['carta'] as Map, modo: modo, pasta: pasta, uid: uid);
  }

  Future<List<PessoaEmail>> enderecos(String q) async => _l((await _busca('/enderecos', {'q': q}))['itens'], PessoaEmail.de);

  Future<void> marcar(String pasta, Iterable<int> uids, String marca, bool ligar) =>
      _manda('/marcar', {'pasta': pasta, 'uids': uids.join(','), 'marca': marca, 'ligar': ligar});

  /// `para`: uma pasta, ou `@arquivo`, `@spam`, `@lixeira`, `@entrada`. Devolve a frase do resultado.
  Future<String> mover(String pasta, List<int> uids, String para) async {
    final r = await _manda('/mover', {'pasta': pasta, 'uids': uids.join(','), 'para': para});
    final n = _i(r['n']);
    if (r['feito'] == 'apagadas') return n == 1 ? 'Mensagem apagada.' : '$n mensagens apagadas.';
    return '${n == 1 ? 'Foi para' : '$n mensagens foram para'} ${_s(r['para'])}.';
  }

  Future<String> pasta(String acao, {String pasta = '', String nome = ''}) async =>
      _s((await _manda('/pasta', {'acao': acao, 'pasta': pasta, 'nome': nome}, tempo: const Duration(minutes: 2)))['pasta']);

  /// Guarda em Rascunhos e devolve a hora.
  Future<String> rascunho(Map<String, Object?> d) async => _s((await _manda('/rascunho', d, tempo: const Duration(minutes: 3)))['quando']);

  /// Envia e devolve o aviso, quando houver (um destinatário recusado, por exemplo).
  Future<String> enviar(Map<String, Object?> d) async => _s((await _manda('/enviar', d, tempo: const Duration(minutes: 3)))['aviso']);

  Future<void> descartar(String envio, List<String> tokens) => _manda('/descartar', {'envio': envio, 'anexos': jsonEncode(tokens)});

  Future<(String, int)> anexoIniciar(String nome, int tamanho, String mime) async {
    final r = await _manda('/anexo/iniciar', {'nome': nome, 'tamanho': tamanho, 'mime': mime});
    return (_s(r['id']), max(65536, _i(r['parte'])));
  }

  Future<int> anexoParte(String id, int inicio, List<int> bytes) async {
    final r = await api.pedaco('$prefixoEmail/email/anexo/parte', _campos({'id': id, 'inicio': inicio}), bytes);
    return _i((r as Map)['recebido']);
  }

  Future<AnexoPronto> anexoConcluir(String id) async => AnexoPronto.de((await _manda('/anexo/concluir', {'id': id}))['anexo'] as Map);

  Future<void> anexoCancelar({String id = '', String token = ''}) => _manda('/anexo/cancelar', {if (id.isNotEmpty) 'id': id, if (token.isNotEmpty) 'token': token});

  Future<(AusenciaEmail, List<String>, bool)> ajustes() async {
    final r = await _busca('/ajustes');
    return (AusenciaEmail.de(r['ausencia']), [for (final x in (r['remetentes'] as List? ?? const [])) '$x'], _b(r['aviso']));
  }

  Future<bool> salvarAusencia(AusenciaEmail a) async =>
      _b((await _manda('/ausencia', {'ativa': a.ativa, 'inicio': a.inicio, 'fim': a.fim, 'assunto': a.assunto, 'texto': a.texto}))['ativa']);
  Future<AssinaturaEmail> salvarAssinatura(String texto, bool auto) async => AssinaturaEmail.de((await _manda('/assinatura', {'texto': texto, 'auto': auto}))['assinatura']);
  Future<void> salvarAviso(bool v) => _manda('/preferencias', {'aviso': v});
  Future<void> imagensSempre(String remetente, bool ligar) => _manda('/imagens-sempre', {'remetente': remetente, 'ligar': ligar});

  /// A IA pode demorar mais que os outros pedidos.
  Future<Map> ia(Map<String, Object?> d) => _manda('/ia', d, tempo: const Duration(minutes: 2));

  /// O arquivo `.eml` da mensagem.
  String original(String pasta, int uid) =>
      '$prefixoEmail/email/original?${Uri(queryParameters: {'caixa': '$caixa', 'pasta': pasta, 'uid': '$uid'}).query}';

  Future<File> baixar(String url, File destino) => api.baixar(caminho(url), destino);
}

const _un = ['B', 'KB', 'MB', 'GB'];
String tamanhoEmail(int b) {
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < 3) {
    v /= 1024;
    i++;
  }
  final t = i == 0 || v >= 100 ? v.round().toString() : v.toStringAsFixed(1).replaceAll('.', ',').replaceAll(RegExp(r',0$'), '');
  return '$t ${_un[i]}';
}

const _dias = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];
String _dd(int n) => n.toString().padLeft(2, '0');

/// Na lista: a hora de hoje, o dia da semana, a data. Na mensagem (`inteiro`), dia e hora.
String quandoEmail(int epoch, {bool inteiro = false, DateTime? agora}) {
  if (epoch <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(epoch * 1000), h = agora ?? DateTime.now();
  final hm = '${_dd(d.hour)}:${_dd(d.minute)}', data = '${_dd(d.day)}/${_dd(d.month)}';
  final dif = DateTime(h.year, h.month, h.day).difference(DateTime(d.year, d.month, d.day)).inHours ~/ 23;
  if (inteiro) {
    final dia = dif == 0 ? 'hoje' : dif == 1 ? 'ontem' : '${_dias[d.weekday - 1]}, $data${d.year != h.year ? '/${d.year}' : ''}';
    return '$dia, $hm';
  }
  if (dif <= 0) return hm;
  if (dif == 1) return 'ontem';
  if (dif < 7) return _dias[d.weekday - 1];
  return d.year == h.year ? data : '$data/${_dd(d.year % 100)}';
}
