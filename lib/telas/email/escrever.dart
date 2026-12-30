// Escrever um e-mail: novo, resposta, encaminhamento ou rascunho.
//
// ⚠️ O número do envio (`CartaInicial.envio`) nasce quando esta tela abre e vai em todo
// salvamento e no envio: é ele que impede o clique duplo de mandar duas vezes e faz o
// rascunho se atualizar em vez de duplicar.
//
// ⚠️ Nada do que a pessoa escreveu se perde por erro: em qualquer falha a tela fica como
// está; fechar guarda em Rascunhos; e, se a tela morrer com texto por salvar (a sessão
// caiu, o app fechou), o texto fica neste computador e é oferecido de volta.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as cam;
import 'package:path_provider/path_provider.dart';

import '../../api/cliente.dart';
import '../../servicos/controle.dart';
import '../../tema.dart';
import '../../widgets/comum.dart';
import '../conversas/formato.dart';
import 'corpo.dart';
import 'email_api.dart';
import 'enderecos.dart';
import 'pecas.dart';
import 'texto.dart';

/// A cópia deste computador, para o texto não se perder (com o id de quem escreveu).
const prefRecuperar = 'email_recuperar';

const _mimes = {
  'pdf': 'application/pdf', 'png': 'image/png', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'gif': 'image/gif', 'webp': 'image/webp', 'txt': 'text/plain', 'csv': 'text/csv',
  'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation', 'zip': 'application/zip', 'xml': 'application/xml', 'mp3': 'audio/mpeg', 'mp4': 'video/mp4',
};

class _Subindo {
  final String nome;
  final int tamanho;
  double parte = 0;
  String id = '';
  bool fora = false;
  _Subindo(this.nome, this.tamanho);
}

class EscreverEmail extends StatefulWidget {
  final Controle c;

  /// Só desta tela, presa à caixa em que o e-mail começou (trocar de caixa na lista não o muda).
  final EmailApi api;
  final ConfigEmail cfg;
  final CartaInicial carta;
  final VoidCallback aoMinimizar;

  /// Terminou: fechado, enviado ou descartado (`recarregar` = as pastas mudaram).
  final void Function(bool recarregar) aoFechar;

  /// O descarte termina depois de a tela já ter fechado: as pastas mudaram.
  final VoidCallback aoMudarPastas;
  final void Function(String mailto) aoEscrever;
  const EscreverEmail(this.c, this.api, this.cfg, this.carta, {super.key, required this.aoMinimizar, required this.aoFechar, required this.aoMudarPastas, required this.aoEscrever});

  @override
  State<EscreverEmail> createState() => EscreverEmailState();
}

class EscreverEmailState extends State<EscreverEmail> {
  final _para = Enderecos(), _cc = Enderecos(), _cco = Enderecos();
  final _assunto = TextEditingController();
  final _t = ControladorFormatado();
  final _foco = FocusNode(), _focoAssunto = FocusNode();
  final _rolagem = ScrollController();

  CartaInicial get carta => widget.carta;
  EmailApi get api => widget.api;

  /// O trecho do rascunho que o app não sabe editar (tabela, imagem): vai junto, intacto.
  String _fixo = '';
  late List<AnexoPronto> _anexos = [...carta.anexos];
  final List<_Subindo> _subindo = [];
  late bool _incluir = carta.incluir;
  late bool _assinar = carta.assinatura ?? widget.cfg.assinatura.auto;
  bool _verCc = false, _sujo = false, _enviando = false, _travado = false, _terminou = false, _arrastando = false;
  String _erro = '', _estado = '';
  bool _estadoRuim = false;
  int _anterior = 0;
  DateTime? _salvoEm;
  Future<void>? _salvando;
  Future<void> _filaAnexos = Future.value();
  Timer? _auto;

  // A mensagem original (Ver).
  MensagemEmail? _original;
  bool _verOriginal = false, _buscandoOriginal = false;

  // Ajuda da IA.
  bool _iaAberta = false, _iaOcupada = false, _iaTroca = false;
  final _pedido = TextEditingController();
  String _tom = 'cordial', _iaMsg = '';
  bool _iaErro = false;
  TextoLido? _proposta;
  (List<Parte>, bool)? _volta;

  @override
  void initState() {
    super.initState();
    _para.carregar(carta.para);
    _cc.carregar(carta.cc);
    _cco.carregar(carta.cco);
    _verCc = !_cc.vazio || !_cco.vazio;
    _assunto.text = carta.assunto;
    final lido = lerTexto(carta.html);
    if (lido.simples) {
      _t.carregarPartes(lido.partes);
      _t.selection = const TextSelection.collapsed(offset: 0);
    } else {
      _fixo = carta.html;
    }
    _anterior = _marca();
    if (carta.doRascunho) _salvoEm = DateTime.now();
    _t.addListener(_mudouTexto);
    _assunto.addListener(_mudouAssunto);
    _foco.onKeyEvent = _tecla;
    widget.c.emailAberto = _aberto;
    widget.c.guardarEmail = guardar;
    _auto = Timer.periodic(const Duration(seconds: 4), (_) => _salvarSozinho());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _para.vazio ? _para.foco.requestFocus() : _foco.requestFocus();
    });
  }

  @override
  void dispose() {
    _auto?.cancel();
    if (!_terminou && _sujo && temAlgo) _copiaLocal();
    // Trocando um e-mail por outro, o novo já ligou os dele: só solta os que são meus.
    if (widget.c.emailAberto == _aberto) widget.c.emailAberto = null;
    if (widget.c.guardarEmail == guardar) widget.c.guardarEmail = null;
    for (final x in _subindo) {
      x.fora = true;
    }
    for (final e in [_para, _cc, _cco]) {
      e.dispose();
    }
    _assunto.dispose();
    _t.dispose();
    _foco.dispose();
    _focoAssunto.dispose();
    _rolagem.dispose();
    _pedido.dispose();
    super.dispose();
  }

  /* --------------------------- estado --------------------------- */

  bool get _escreveu => !_t.vazio || _fixo.isNotEmpty;
  bool get temAlgo => _escreveu || _anexos.isNotEmpty || _subindo.isNotEmpty || !_para.vazio || !_cc.vazio || !_cco.vazio || _assunto.text.trim().isNotEmpty;
  bool get enviando => _enviando;
  bool get sujo => _sujo;
  bool get enviandoAnexo => _subindo.isNotEmpty;
  bool _aberto() => !_terminou && (_enviando || _subindo.isNotEmpty || (_sujo && temAlgo));
  int get uidOriginal => carta.uid;
  bool get ehResposta => carta.modo == 'responder' || carta.modo == 'todos';

  /// "Continuar escrevendo: …"
  String get nome => _assunto.text.trim().isEmpty ? 'sem assunto' : _assunto.text.trim();
  String get _titulo => carta.doRascunho
      ? 'Rascunho'
      : switch (carta.modo) { 'responder' => 'Responder', 'todos' => 'Responder a todos', 'encaminhar' => 'Encaminhar', _ => 'Novo e-mail' };

  void focar() => _foco.requestFocus();
  void _mudou() {
    _sujo = true;
    if (mounted) setState(() {});
  }

  /// O texto e os estilos: pôr uma palavra em negrito também é mudança a salvar.
  int _marca() => Object.hash(_t.text, Object.hashAll(_t.estilos));

  void _mudouTexto() {
    final m = _marca();
    if (m != _anterior) {
      _anterior = m;
      _sujo = true;
    }
    if (mounted) setState(() {});
  }

  String _assuntoAntes = '';
  void _mudouAssunto() {
    if (_assunto.text == _assuntoAntes) return;
    _assuntoAntes = _assunto.text;
    if (_assunto.text != carta.assunto || _sujo) _mudou();
  }

  /// O texto recuperado deste computador ainda não está em Rascunhos.
  void marcarNaoSalvo() => _mudou();

  /// A assinatura do perfil mudou em Ajustes.
  void assinaturaMudou() => setState(() {});

  /// Outra pessoa da caixa respondeu enquanto esta escrevia.
  void jaRespondida(int uid, RespondidaPor por) {
    if (_terminou || _enviando || carta.uid != uid || !ehResposta) return;
    _falha('${por.nome} respondeu esta mensagem agora. Confira antes de enviar a sua.');
  }

  void _falha(String m) {
    if (!mounted) return;
    setState(() => _erro = m);
    if (m.isNotEmpty && _rolagem.hasClients) _rolagem.animateTo(0, duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
  }

  bool _copiou = false;
  void _semCopia() {
    if (_copiou) widget.c.arm.definir(prefRecuperar, null);
    _copiou = false;
  }

  void _copiaLocal() {
    _copiou = true;
    try {
      widget.c.arm.definir(prefRecuperar, {
        'uid': widget.c.meuId, 'caixa': api.caixa, 'para': _para.valor, 'cc': _cc.valor, 'cco': _cco.valor, 'assunto': _assunto.text, 'html': _html(), 'em': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  /* --------------------------- salvar --------------------------- */

  String _html() {
    final t = _t.vazio ? '' : htmlDoTexto(_t.text, _t.estilos);
    if (_fixo.isEmpty) return t;
    return t.isEmpty ? _fixo : '$t<br><br>$_fixo';
  }

  Map<String, Object?> _dados() => {
        'envio': carta.envio, 'para': _para.valor, 'cc': _cc.valor, 'cco': _cco.valor, 'assunto': _assunto.text, 'html': _html(),
        'anexos': jsonEncode([for (final a in _anexos) a.token]), 'assinatura': _assinar && widget.cfg.assinatura.html.isNotEmpty, 'modo': carta.modo, 'pasta': carta.pasta, 'uid': carta.uid, 'incluir': _incluir,
      };

  void _salvarSozinho() {
    if (!_sujo || _enviando || _travado || _terminou || _salvando != null || _subindo.isNotEmpty || !temAlgo) return;
    // Com anexo pesado o rascunho inteiro sobe de novo: espaça mais.
    final pesado = _anexos.fold<int>(0, (s, a) => s + a.tamanho) > 2 * 1024 * 1024;
    final ha = _salvoEm == null ? const Duration(days: 1) : DateTime.now().difference(_salvoEm!);
    if (ha > Duration(seconds: pesado ? 120 : 20)) unawaited(_salvar().catchError((_) {}));
  }

  /// Um salvamento por vez: dois juntos deixariam dois rascunhos.
  Future<void> _salvar() async {
    final em = _salvando;
    if (em != null) {
      await em;
      if (_sujo && !_terminou) return _salvar();
      return;
    }
    final f = _salvarJa();
    _salvando = f;
    try {
      await f;
    } finally {
      _salvando = null;
    }
  }

  Future<void> _salvarJa() async {
    _sujo = false;
    _diz('Salvando…');
    try {
      final h = await api.rascunho(_dados());
      _salvoEm = DateTime.now();
      _semCopia();
      _diz('Salvo às $h');
    } catch (_) {
      _salvoEm = DateTime.now();
      _sujo = true;
      _diz('Ainda não salvo', ruim: true);
      rethrow;
    }
  }

  void _diz(String t, {bool ruim = false}) {
    _estado = t;
    _estadoRuim = ruim;
    if (mounted) setState(() {});
  }

  /// Guarda o que houver em Rascunhos (antes de abrir outro, de sair, de atualizar o app).
  /// Sem conseguir, o texto fica neste computador e o erro diz por quê.
  Future<void> guardar() async {
    if (_terminou) return;
    if (_enviando) throw const ApiErro(0, 'Espere o envio terminar.');
    if (!temAlgo) return;
    if (_subindo.isNotEmpty) {
      _copiaLocal();
      throw const ApiErro(0, 'Espere os anexos terminarem de subir, ou tire-os.');
    }
    if (!_sujo) return;
    try {
      await _salvar();
    } catch (_) {
      _copiaLocal();
      rethrow;
    }
  }

  void minimizar() {
    if (_sujo && temAlgo && !_enviando && _subindo.isEmpty) unawaited(_salvar().catchError((_) {}));
    widget.aoMinimizar();
  }

  Future<void> fechar() async {
    if (_enviando) return;
    if (_travado || !temAlgo || (!_sujo && (_salvoEm != null || carta.modo != 'novo'))) return _acabou(_salvoEm != null);
    try {
      await guardar();
      _acabou(true);
      if (mounted) avisar(context, 'Guardado em Rascunhos.');
    } catch (e) {
      _falha(_subindo.isNotEmpty ? erroDe(e) : 'Não consegui guardar em Rascunhos: ${erroDe(e)}');
    }
  }

  void _acabou(bool recarregar) {
    _terminou = true;
    widget.aoFechar(recarregar);
  }

  Future<void> _descartar() async {
    if (_enviando) return;
    if (temAlgo && !await perguntar(context, 'Descartar este e-mail?', texto: 'O texto e os anexos são apagados.', sim: 'Descartar', perigo: true)) return;
    if (!mounted) return;
    final tokens = [for (final a in _anexos) a.token];
    for (final x in _subindo) {
      x.fora = true;
    }
    final salvando = _salvando, a = api, envio = carta.envio, depois = widget.aoMudarPastas;
    _terminou = true;
    widget.aoFechar(false);
    // O rascunho que estiver sendo gravado termina antes, senão ele ficaria para trás.
    try {
      await salvando;
    } catch (_) {}
    try {
      await a.descartar(envio, tokens);
      depois();
    } catch (_) {}
  }

  /* --------------------------- enviar --------------------------- */

  Future<void> _enviar() async {
    if (_enviando || _travado || _terminou) return;
    for (final e in [_para, _cc, _cco]) {
      e.fechar();
    }
    setState(() => _erro = '');
    if (_para.vazio && _cc.vazio && _cco.vazio) {
      _falha('Diga para quem vai o e-mail.');
      return _para.foco.requestFocus();
    }
    final ruim = [..._para.itens, ..._cc.itens, ..._cco.itens].where((x) => !enderecoValido(x)).toList();
    if (ruim.isNotEmpty) return _falha('Confira o endereço "${ruim.first}": falta alguma parte.');
    if (_subindo.isNotEmpty) return _falha('Espere os anexos terminarem de subir.');
    setState(() => _enviando = true);
    var segue = true;
    if (_assunto.text.trim().isEmpty) {
      segue = await perguntar(context, 'Enviar sem assunto?', sim: 'Enviar assim');
    } else if (_anexos.isEmpty && falaDeAnexo.hasMatch(_t.text)) {
      segue = await perguntar(context, 'Faltou o anexo?', texto: 'Você escreveu sobre um anexo, mas não há nenhum.', sim: 'Enviar assim');
    }
    if (!mounted) return;
    if (!segue) return setState(() => _enviando = false);
    _diz('Enviando…');
    try {
      // Espera o rascunho que estiver sendo gravado: o envio é quem o apaga.
      await _salvando;
    } catch (_) {}
    try {
      final aviso = await api.enviar(_dados());
      _sujo = false;
      _terminou = true;
      _semCopia();
      if (!mounted) return;
      final m = ScaffoldMessenger.maybeOf(context), nav = Navigator.of(context, rootNavigator: true);
      widget.aoFechar(true);
      if (aviso.isNotEmpty) {
        if (nav.mounted) await informar(nav.context, 'O e-mail saiu, com um aviso', aviso);
      } else {
        m?.hideCurrentSnackBar();
        m?.showSnackBar(const SnackBar(content: Text('E-mail enviado.'), behavior: SnackBarBehavior.floating, width: 520));
      }
    } catch (e) {
      _enviando = false;
      _sujo = true;
      final er = e is ApiErro ? e : null;
      _travado = er?.tipo == 'incerto';
      _diz('');
      _falha(er?.semRede ?? false ? '${er!.mensagem} Se a internet caiu durante o envio, clique em Enviar de novo: ele não sai duas vezes.' : erroDe(e));
    }
  }

  /* --------------------------- anexos --------------------------- */

  int get _soma => _anexos.fold<int>(0, (s, a) => s + a.tamanho) + _subindo.fold<int>(0, (s, a) => s + a.tamanho);

  void anexar(List<File> arquivos) {
    if (_enviando || _terminou) return;
    final max = widget.cfg.maxTotal;
    _erro = '';
    for (final f in arquivos) {
      final nome = cam.basename(f.path);
      int n;
      try {
        if (FileSystemEntity.isDirectorySync(f.path)) {
          _erro = '$nome é uma pasta. Anexe os arquivos dela, ou um .zip.';
          continue;
        }
        n = f.lengthSync();
      } catch (_) {
        _erro = 'Não consegui ler o arquivo $nome.';
        continue;
      }
      if (n == 0) {
        _erro = 'O arquivo $nome está vazio.';
        continue;
      }
      if (_anexos.length + _subindo.length >= widget.cfg.maxQtd) {
        _erro = 'Anexe até ${widget.cfg.maxQtd} arquivos por mensagem.';
        break;
      }
      if (_soma + n > max) {
        _erro = '$nome não cabe: os anexos passariam de ${tamanhoEmail(max)}.';
        continue;
      }
      final a = _Subindo(nome, n);
      _subindo.add(a);
      _sujo = true;
      _filaAnexos = _filaAnexos.then((_) => a.fora ? null : _subir(a, f));
    }
    setState(() {});
    if (_erro.isNotEmpty) _falha(_erro);
  }

  Future<void> _subir(_Subindo a, File f) async {
    RandomAccessFile? r;
    try {
      final (id, parte) = await api.anexoIniciar(a.nome, a.tamanho, _mimes[cam.extension(a.nome).replaceFirst('.', '').toLowerCase()] ?? '');
      a.id = id;
      r = await f.open();
      var ini = 0, falhas = 0;
      while (ini < a.tamanho) {
        if (a.fora) return;
        await r.setPosition(ini);
        final bytes = await r.read(min(parte, a.tamanho - ini));
        if (bytes.isEmpty) throw const ApiErro(0, 'o arquivo mudou enquanto subia.');
        try {
          ini = await api.anexoParte(id, ini, bytes);
          falhas = 0;
        } on ApiErro catch (e) {
          if (++falhas > 5 || !(e.semRede || e.recebido != null)) rethrow;
          if (e.recebido != null) {
            ini = e.recebido!;
          } else {
            await Future<void>.delayed(Duration(seconds: falhas));
          }
        }
        a.parte = ini / a.tamanho;
        if (mounted) setState(() {});
      }
      if (a.fora) return;
      final pronto = await api.anexoConcluir(id);
      if (a.fora) {
        unawaited(api.anexoCancelar(token: pronto.token).catchError((_) {}));
        return;
      }
      _subindo.remove(a);
      _anexos = [..._anexos, pronto];
      _mudou();
    } catch (e) {
      if (a.fora) return;
      _subindo.remove(a);
      _falha('${a.nome}: ${erroDe(e)}');
    } finally {
      await r?.close();
    }
  }

  void _tirarSubindo(_Subindo a) {
    a.fora = true;
    _subindo.remove(a);
    if (a.id.isNotEmpty) unawaited(api.anexoCancelar(id: a.id).catchError((_) {}));
    _mudou();
  }

  void _tirarAnexo(AnexoPronto a) {
    _anexos = [for (final x in _anexos) if (x.token != a.token) x];
    unawaited(api.anexoCancelar(token: a.token).catchError((_) {}));
    _mudou();
  }

  Future<void> _escolher() async {
    final r = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (r != null && mounted) anexar([for (final f in r.files) if (f.path != null) File(f.path!)]);
  }

  /* --------------------------- editor --------------------------- */

  /// Arquivo copiado → anexo. Texto → texto (tabela do Excel traz uma foto junto: vale o
  /// texto). Só imagem (um print) → anexo.
  Future<void> _colar() async {
    try {
      final fs = await Pasteboard.files();
      if (fs.isNotEmpty) return anexar(fs.map(File.new).toList());
    } catch (_) {}
    final t = ((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (t.isNotEmpty) return _t.inserir(t);
    try {
      final img = await Pasteboard.image;
      if (img == null || img.isEmpty) return;
      final d = DateTime.now();
      String dd(int n) => n.toString().padLeft(2, '0');
      final f = File(cam.join((await getTemporaryDirectory()).path, 'conecta-callcenter-prints', 'print-${d.year}${dd(d.month)}${dd(d.day)}-${dd(d.hour)}${dd(d.minute)}${dd(d.second)}.png'));
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(img);
      if (mounted) anexar([f]);
    } catch (_) {}
  }

  int _inicioDaLinha(int pos) => pos <= 0 ? 0 : _t.text.lastIndexOf('\n', pos - 1) + 1;

  /// Põe ou tira a marca de lista nas linhas da seleção.
  void _lista() {
    final s = _t.selection.isValid ? _t.selection : TextSelection.collapsed(offset: _t.text.length);
    final inicios = <int>[_inicioDaLinha(s.start)];
    for (var i = _t.text.indexOf('\n', inicios.first); i >= 0 && i < s.end; i = _t.text.indexOf('\n', i + 1)) {
      inicios.add(i + 1);
    }
    final tira = inicios.every((i) => _t.text.startsWith('• ', i));
    var ini = s.start, fim = s.end;
    for (final i in inicios.reversed) {
      final ja = _t.text.startsWith('• ', i);
      if (tira) {
        _t.value = TextEditingValue(text: _t.text.replaceRange(i, i + 2, ''), selection: const TextSelection.collapsed(offset: 0));
        fim -= 2;
        if (i < ini) ini = max(i, ini - 2);
      } else if (!ja) {
        _t.value = TextEditingValue(text: _t.text.replaceRange(i, i, '• '), selection: const TextSelection.collapsed(offset: 0));
        fim += 2;
        if (i <= ini) ini += 2;
      }
    }
    final n = _t.text.length;
    _t.selection = TextSelection(baseOffset: ini.clamp(0, n), extentOffset: max(ini, fim).clamp(0, n));
    _foco.requestFocus();
  }

  KeyEventResult _tecla(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, hw = HardwareKeyboard.instance;
    final mod = Platform.isMacOS ? hw.isMetaPressed : hw.isControlPressed;
    if (mod && !hw.isAltPressed) {
      if (k == LogicalKeyboardKey.keyB) return _feito(_t.alternarNegrito);
      if (k == LogicalKeyboardKey.keyI) return _feito(_t.alternarItalico);
      if (k == LogicalKeyboardKey.keyU) return _feito(_t.alternarSublinhado);
      if (k == LogicalKeyboardKey.keyV && !hw.isShiftPressed) return _feito(() => unawaited(_colar()));
      return KeyEventResult.ignored;
    }
    // Enter dentro da lista: a linha seguinte também é item; num item vazio, a lista acaba.
    final s = _t.selection;
    if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && s.isValid && s.isCollapsed && !hw.isShiftPressed) {
      final i = _inicioDaLinha(s.start);
      if (_t.text.startsWith('• ', i) && s.start >= i + 2) {
        var fim = _t.text.indexOf('\n', s.start);
        if (fim < 0) fim = _t.text.length;
        if (_t.text.substring(i + 2, fim).trim().isEmpty) {
          _t.value = TextEditingValue(text: _t.text.replaceRange(i, fim, ''), selection: TextSelection.collapsed(offset: i));
        } else {
          _t.inserir('\n• ');
        }
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _feito(VoidCallback f) {
    f();
    return KeyEventResult.handled;
  }

  /* --------------------------- IA --------------------------- */

  void _iaDiz(String m, bool erro) {
    if (!mounted) return;
    setState(() {
      _iaMsg = m;
      _iaErro = erro;
    });
  }

  Future<void> _pedirIa(String acao) async {
    if (_iaOcupada) return;
    if (acao == 'escrever' && _pedido.text.trim().isEmpty) return _iaDiz('Diga em poucas palavras o que o e-mail precisa dizer.', true);
    if (acao == 'melhorar' && _t.vazio) return _iaDiz('Escreva o texto primeiro.', true);
    setState(() {
      _iaOcupada = true;
      _proposta = null;
      _volta = null;
      _iaMsg = 'Escrevendo…';
      _iaErro = false;
    });
    try {
      final r = await api.ia(acao == 'melhorar'
          ? {'acao': acao, 'tom': _tom, 'html': htmlDoTexto(_t.text, _t.estilos)}
          : {'acao': acao, 'tom': _tom, 'pedido': _pedido.text, 'pasta': carta.pasta.isEmpty ? 'INBOX' : carta.pasta, 'uid': ehResposta ? carta.uid : 0});
      if (!mounted) return;
      setState(() {
        _proposta = lerTexto((r['html'] ?? '').toString());
        _iaTroca = acao == 'melhorar';
        _iaMsg = '';
      });
    } catch (e) {
      _iaDiz(erroDe(e), true);
    } finally {
      if (mounted) setState(() => _iaOcupada = false);
    }
  }

  List<Parte> _partesAgora() {
    final es = _t.estilos, s = _t.text, out = <Parte>[];
    var k = 0;
    while (k < s.length) {
      var j = k;
      while (j < s.length && es[j] == es[k]) {
        j++;
      }
      out.add(Parte(s.substring(k, j), es[k]));
      k = j;
    }
    return out;
  }

  void _usarProposta() {
    final p = _proposta;
    if (p == null) return;
    _volta = (_partesAgora(), true);
    final resto = _iaTroca || _t.vazio ? const <Parte>[] : [const Parte('\n\n', Estilo.nada), ..._partesAgora()];
    _t.carregarPartes([...p.partes, ...resto]);
    setState(() {
      _proposta = null;
      _iaMsg = 'Pronto. Leia antes de enviar.';
      _iaErro = false;
    });
    _mudou();
  }

  void _voltar() {
    final v = _volta;
    if (v == null) return;
    _t.carregarPartes(v.$1);
    setState(() {
      _volta = null;
      _iaMsg = '';
    });
    _mudou();
  }

  /* --------------------------- original --------------------------- */

  Future<void> _mostrarOriginal() async {
    if (_original != null || _verOriginal) return setState(() => _verOriginal = !_verOriginal);
    setState(() => _buscandoOriginal = true);
    try {
      final m = await api.mensagem(carta.pasta, carta.uid, ler: false);
      if (mounted) {
        setState(() {
          _original = m;
          _verOriginal = true;
        });
      }
    } catch (e) {
      if (mounted) avisar(context, erroDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _buscandoOriginal = false);
    }
  }

  /* --------------------------- tela --------------------------- */

  Widget _linha(String rotulo, Widget campo, {Widget? depois, String? dica}) {
    final p = context.pal;
    final r = SizedBox(width: 66, child: Text(rotulo, style: TextStyle(color: p.muted, fontSize: 13.5)));
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.cardBorder))),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [dica == null ? r : Tooltip(message: dica, child: r), Expanded(child: campo), if (depois != null) depois]),
    );
  }

  Widget _caixa(bool v, String texto, ValueChanged<bool> f, {Widget? depois}) => Row(children: [
        Checkbox(value: v, onChanged: (x) => f(x ?? false), visualDensity: VisualDensity.compact),
        Flexible(child: GestureDetector(onTap: () => f(!v), child: Text(texto, style: const TextStyle(fontSize: 13.5)))),
        if (depois != null) depois,
      ]);

  Widget _bloco(Widget filho, {Color? fundo}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 4, bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: fundo ?? context.pal.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: context.pal.cardBorder)),
        child: filho,
      );

  Widget _painelIa(Paleta p) => _bloco(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: _pedido, minLines: 2, maxLines: 5, maxLength: 1500, decoration: const InputDecoration(labelText: 'O que o e-mail precisa dizer?', counterText: '', alignLabelWithHint: true)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String>(
            value: _tom,
            isDense: true,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(10),
            items: const [
              DropdownMenuItem(value: 'cordial', child: Text('Tom cordial')),
              DropdownMenuItem(value: 'direto', child: Text('Tom direto')),
              DropdownMenuItem(value: 'formal', child: Text('Tom formal')),
            ],
            onChanged: (v) => setState(() => _tom = v ?? _tom),
          ),
          FilledButton(onPressed: _iaOcupada ? null : () => _pedirIa('escrever'), child: const Text('Escrever para mim')),
          OutlinedButton(onPressed: _iaOcupada || _t.vazio ? null : () => _pedirIa('melhorar'), child: const Text('Melhorar o que escrevi')),
        ]),
        if (_iaMsg.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              if (_iaOcupada) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
              Flexible(child: Text(_iaMsg, style: TextStyle(fontSize: 13.5, color: _iaErro ? p.danger : p.text))),
              if (_volta != null) TextButton(onPressed: _voltar, child: const Text('Voltar ao que estava')),
            ]),
          ),
        if (_proposta != null) ...[
          _bloco(
            SelectableText.rich(TextSpan(style: TextStyle(fontSize: 14, height: 1.5, color: p.text), children: [
              for (final x in _proposta!.partes)
                TextSpan(
                    text: x.texto,
                    style: TextStyle(
                        fontWeight: x.estilo.b ? FontWeight.w700 : null, fontStyle: x.estilo.i ? FontStyle.italic : null, decoration: x.estilo.u ? TextDecoration.underline : null)),
            ])),
            fundo: p.card,
          ),
          Row(children: [
            FilledButton(onPressed: _usarProposta, child: Text(_iaTroca ? 'Trocar o meu texto por este' : 'Usar este texto')),
            const SizedBox(width: 8),
            TextButton(onPressed: () => setState(() => _proposta = null), child: const Text('Não usar')),
          ]),
        ],
      ]));

  Widget _chip(String nome, String detalhe, VoidCallback tirar, {double? parte}) {
    final p = context.pal;
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: p.cardBorder)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        parte == null
            ? Icon(Icons.attach_file_rounded, size: 17, color: p.muted)
            : SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, value: parte <= 0 ? null : parte)),
        const SizedBox(width: 7),
        Flexible(child: Text(nome, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
        const SizedBox(width: 7),
        Text(detalhe, style: TextStyle(fontSize: 12, color: p.muted)),
        BotaoIcone(Icons.close_rounded, 'Tirar $nome', _enviando ? null : tirar, tam: 16),
      ]),
    );
  }

  String _atalho(String t) => Platform.isMacOS ? '⌘$t' : 'Ctrl+$t';

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    _t.brilho = Theme.of(context).brightness;
    _t.corTexto = p.text;
    final at = _t.atual, ass = widget.cfg.assinatura, temOriginal = carta.uid > 0 && carta.modo != 'novo';
    final corpo = ListView(controller: _rolagem, padding: const EdgeInsets.fromLTRB(18, 6, 18, 18), children: [
      if (_erro.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: FaixaAviso(Icons.error_outline_rounded, _erro, erro: true)),
      _linha('Para', CampoEnderecos(_para, rotulo: 'Para', buscar: api.enderecos, aoMudar: _mudou),
          depois: _verCc ? null : TextButton(onPressed: () => setState(() => _verCc = true), child: const Text('Cc e Cco'))),
      if (_verCc) ...[
        _linha('Cc', CampoEnderecos(_cc, rotulo: 'Cc', buscar: api.enderecos, aoMudar: _mudou)),
        _linha('Cco', CampoEnderecos(_cco, rotulo: 'Cco', buscar: api.enderecos, aoMudar: _mudou), dica: 'Quem está em Cco recebe, e os outros não ficam sabendo'),
      ],
      _linha(
        'Assunto',
        TextField(
          controller: _assunto,
          focusNode: _focoAssunto,
          maxLength: 500,
          style: TextStyle(fontSize: 14, color: p.text, fontWeight: FontWeight.w600),
          onSubmitted: (_) => _foco.requestFocus(),
          decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, counterText: '', contentPadding: EdgeInsets.symmetric(vertical: 7)),
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        BotaoIcone(Icons.format_bold_rounded, 'Negrito (${_atalho('B')})', _t.alternarNegrito, ligado: at.b),
        BotaoIcone(Icons.format_italic_rounded, 'Itálico (${_atalho('I')})', _t.alternarItalico, ligado: at.i),
        BotaoIcone(Icons.format_underlined_rounded, 'Sublinhado (${_atalho('U')})', _t.alternarSublinhado, ligado: at.u),
        BotaoIcone(Icons.format_list_bulleted_rounded, 'Lista', _lista),
        const Spacer(),
        if (widget.cfg.ia)
          TextButton.icon(
              onPressed: () => setState(() => _iaAberta = !_iaAberta), icon: const Icon(Icons.auto_awesome_outlined, size: 18), label: Text(_iaAberta ? 'Fechar a ajuda da IA' : 'Ajuda da IA')),
      ]),
      if (_iaAberta) _painelIa(p),
      TextField(
        controller: _t,
        focusNode: _foco,
        minLines: _fixo.isEmpty ? 10 : 4,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(fontSize: 15, height: 1.5, color: p.text),
        decoration: InputDecoration(
          hintText: _fixo.isEmpty ? 'Escreva aqui' : 'Escreva aqui para acrescentar um texto antes do que está embaixo',
          filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, contentPadding: const EdgeInsets.symmetric(vertical: 8),
        ),
      ),
      if (_fixo.isNotEmpty) ...[
        FaixaAviso(Icons.info_outline_rounded, 'Este rascunho tem tabela, imagem ou cores feitas no site. Ele vai assim como está.', acoes: [
          TextButton(
            onPressed: () async {
              if (!await perguntar(context, 'Editar como texto simples?', texto: 'Tabelas, imagens e cores deste rascunho somem. O texto fica.', sim: 'Editar o texto')) return;
              if (!mounted) return;
              final x = lerTexto(_fixo).partes;
              _fixo = '';
              _t.carregarPartes([..._partesAgora(), if (!_t.vazio) const Parte('\n\n', Estilo.nada), ...x]);
              _mudou();
            },
            child: const Text('Editar como texto simples'),
          ),
        ]),
        CorpoEmail(api.api, _fixo, '', aoEscrever: widget.aoEscrever, dobrar: false),
        const SizedBox(height: 10),
      ],
      if (ass.html.isNotEmpty) ...[
        _caixa(_assinar, 'Incluir minha assinatura', (v) {
          _assinar = v;
          _mudou();
        }),
        if (_assinar)
          _bloco(HtmlWidget(ass.html, baseUrl: Uri.tryParse((widget.c.aparencia?['site_url'] ?? '').toString()), textStyle: TextStyle(fontSize: 13.5, color: p.text), onTapUrl: (_) => true)),
      ],
      if (temOriginal) ...[
        _caixa(_incluir, carta.modo == 'encaminhar' ? 'Incluir a mensagem encaminhada' : 'Incluir a mensagem original embaixo', (v) {
          _incluir = v;
          _mudou();
        }, depois: TextButton(onPressed: _buscandoOriginal ? null : _mostrarOriginal, child: Text(_buscandoOriginal ? 'Abrindo…' : _verOriginal ? 'Esconder' : 'Ver'))),
        if (_verOriginal && _original != null)
          Container(
            margin: const EdgeInsets.only(top: 4, bottom: 8),
            decoration: BoxDecoration(border: Border.all(color: p.cardBorder)),
            child: CorpoEmail(api.api, _original!.html, _original!.css, aoEscrever: widget.aoEscrever, dobrar: false),
          ),
      ],
    ]);

    return Shortcuts(
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): const _Enviar(),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): const _Enviar(),
      },
      child: Actions(
        actions: {_Enviar: CallbackAction<_Enviar>(onInvoke: (_) => unawaited(_enviar()))},
        child: DropTarget(
          enable: !_enviando,
          onDragEntered: (_) => setState(() => _arrastando = true),
          onDragExited: (_) => setState(() => _arrastando = false),
          onDragDone: (d) {
            setState(() => _arrastando = false);
            anexar([for (final x in d.files) File(x.path)]);
          },
          child: Stack(children: [
            Column(children: [
              Container(
                height: 50,
                padding: const EdgeInsets.only(left: 18, right: 8),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.cardBorder))),
                child: Row(children: [
                  Expanded(child: Text(_titulo, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  if (widget.cfg.caixas.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text('Sai de ${widget.cfg.caixas.firstWhere((x) => x.id == api.caixa, orElse: () => widget.cfg.atual).endereco}', style: TextStyle(fontSize: 12.5, color: p.muted)),
                    ),
                  BotaoIcone(Icons.remove_rounded, 'Deixar para depois', _enviando ? null : minimizar),
                  BotaoIcone(Icons.close_rounded, 'Fechar (fica em Rascunhos)', _enviando ? null : fechar),
                ]),
              ),
              Expanded(child: AbsorbPointer(absorbing: _enviando, child: Opacity(opacity: _enviando ? .55 : 1, child: corpo))),
              // Fora da rolagem: o anexo está sempre à vista de quem vai clicar em Enviar.
              if (_anexos.isNotEmpty || _subindo.isNotEmpty)
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 118),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: p.cardBorder))),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final a in _anexos) _chip(a.nome, tamanhoEmail(a.tamanho), () => _tirarAnexo(a)),
                      for (final a in _subindo) _chip(a.nome, '${(a.parte * 100).floor()}%', () => _tirarSubindo(a), parte: a.parte),
                    ]),
                  ),
                ),
              Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: p.cardBorder))),
                child: Row(children: [
                  Tooltip(
                    message: _travado ? 'Confira em Enviados se o e-mail saiu' : 'Enviar (${Platform.isMacOS ? '⌘' : 'Ctrl'}+Enter)',
                    child: FilledButton.icon(
                      onPressed: _enviando || _travado ? null : _enviar,
                      icon: _enviando ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded, size: 18),
                      label: const Text('Enviar'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton.icon(onPressed: _enviando ? null : _escolher, icon: const Icon(Icons.attach_file_rounded, size: 18), label: const Text('Anexar')),
                  if (_soma > 0) Text('${tamanhoEmail(_soma)} de ${tamanhoEmail(widget.cfg.maxTotal)}', style: TextStyle(fontSize: 12.5, color: p.muted)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_estado, textAlign: TextAlign.right, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: _estadoRuim ? p.danger : p.muted))),
                  const SizedBox(width: 6),
                  BotaoIcone(Icons.delete_outline_rounded, 'Descartar este e-mail', _enviando ? null : _descartar),
                ]),
              ),
            ]),
            if (_arrastando)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    margin: const EdgeInsets.all(10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p.card.withValues(alpha: .94), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.primary, width: 2)),
                    child: Text('Solte para anexar', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 18)),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Enviar extends Intent {
  const _Enviar();
}
