// O campo Para/Cc/Cco: cada endereço vira uma etiqueta, com sugestão enquanto se digita
// (os colegas da casa e quem já recebeu e-mail desta caixa).
//
// Enter, vírgula, ponto e vírgula, Tab ou sair do campo fecham o endereço. Um endereço já
// completo NÃO é trocado pela sugestão: quem digitou ana@empresa.com quer esse, e não o
// primeiro da lista.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../tema.dart';
import 'email_api.dart';
import 'texto.dart';

class Enderecos extends ChangeNotifier {
  final List<String> itens = [];
  final texto = TextEditingController();
  final foco = FocusNode();

  void carregar(String s) {
    itens
      ..clear()
      ..addAll(separarEnderecos(s));
    texto.clear();
    notifyListeners();
  }

  /// O que vai para o servidor: as etiquetas e o que ainda está sendo digitado.
  String get valor => [...itens, if (texto.text.trim().isNotEmpty) texto.text.trim()].join(', ');
  bool get vazio => itens.isEmpty && texto.text.trim().isEmpty;

  void juntar(Iterable<String> novos) {
    for (final n in novos) {
      final e = soEndereco(n).toLowerCase();
      if (e.isEmpty || itens.any((x) => soEndereco(x).toLowerCase() == e)) continue;
      itens.add(n.trim());
    }
    notifyListeners();
  }

  /// Fecha o que está digitado em etiqueta.
  bool fechar() {
    final t = texto.text.trim();
    if (t.isEmpty) return false;
    texto.clear();
    juntar(separarEnderecos(t));
    return true;
  }

  void tirar(String s) {
    itens.remove(s);
    notifyListeners();
  }

  @override
  void dispose() {
    texto.dispose();
    foco.dispose();
    super.dispose();
  }
}

class CampoEnderecos extends StatefulWidget {
  final Enderecos e;
  final String rotulo;
  final Future<List<PessoaEmail>> Function(String q) buscar;
  final VoidCallback aoMudar;
  const CampoEnderecos(this.e, {super.key, required this.rotulo, required this.buscar, required this.aoMudar});

  @override
  State<CampoEnderecos> createState() => _CampoEnderecosState();
}

class _CampoEnderecosState extends State<CampoEnderecos> {
  final _portal = OverlayPortalController();
  final _elo = LayerLink();
  List<PessoaEmail> _ops = const [];
  int _alto = 0, _vez = 0;
  Timer? _t;
  Enderecos get e => widget.e;

  @override
  void initState() {
    super.initState();
    e.addListener(_redesenha);
    e.foco.addListener(_foco);
    e.foco.onKeyEvent = _tecla;
  }

  @override
  void dispose() {
    _t?.cancel();
    e.removeListener(_redesenha);
    e.foco.removeListener(_foco);
    super.dispose();
  }

  void _redesenha() {
    if (mounted) setState(() {});
  }

  void _foco() {
    if (e.foco.hasFocus) return;
    _esconder();
    if (e.fechar()) widget.aoMudar();
  }

  void _esconder() {
    _t?.cancel();
    _vez++;
    _ops = const [];
    if (_portal.isShowing) _portal.hide();
  }

  void _digitou(String v) {
    widget.aoMudar();
    final partes = separarEnderecos(v);
    if (RegExp(r'[,;\n]').hasMatch(v) && (partes.length > 1 || RegExp(r'[,;\n]\s*$').hasMatch(v)) && '"'.allMatches(v).length.isEven) {
      // Vírgula digitada (ou uma lista colada): o que está pronto vira etiqueta.
      final resto = RegExp(r'[,;\n]\s*$').hasMatch(v) || enderecoValido(partes.last) ? '' : partes.removeLast();
      e.texto.value = TextEditingValue(text: resto, selection: TextSelection.collapsed(offset: resto.length));
      e.juntar(partes);
      _esconder();
      return;
    }
    _t?.cancel();
    final q = v.trim();
    if (q.length < 2) return _esconder();
    _t = Timer(const Duration(milliseconds: 200), () async {
      final n = ++_vez;
      try {
        final r = await widget.buscar(q);
        if (!mounted || n != _vez || !e.foco.hasFocus) return;
        final ja = e.itens.map((x) => soEndereco(x).toLowerCase()).toSet();
        setState(() {
          _ops = r.where((x) => !ja.contains(x.email.toLowerCase())).take(8).toList();
          _alto = 0;
        });
        _ops.isEmpty ? _portal.hide() : _portal.show();
      } catch (_) {
        // sem sugestão: o endereço pode ser digitado inteiro
      }
    });
  }

  void _usar(PessoaEmail x) {
    e.texto.clear();
    e.juntar([x.campo]);
    _esconder();
    widget.aoMudar();
    e.foco.requestFocus();
  }

  KeyEventResult _tecla(FocusNode n, KeyEvent k) {
    if (k is! KeyDownEvent && k is! KeyRepeatEvent) return KeyEventResult.ignored;
    final t = k.logicalKey;
    final aberta = _ops.isNotEmpty && _portal.isShowing;
    if (aberta && (t == LogicalKeyboardKey.arrowDown || t == LogicalKeyboardKey.arrowUp)) {
      setState(() => _alto = (_alto + (t == LogicalKeyboardKey.arrowDown ? 1 : -1) + _ops.length) % _ops.length);
      return KeyEventResult.handled;
    }
    if (aberta && t == LogicalKeyboardKey.escape) {
      setState(_esconder);
      return KeyEventResult.handled;
    }
    final enter = t == LogicalKeyboardKey.enter || t == LogicalKeyboardKey.numpadEnter;
    if (enter || t == LogicalKeyboardKey.tab) {
      final hw = HardwareKeyboard.instance;
      if (enter && (hw.isControlPressed || hw.isMetaPressed)) return KeyEventResult.ignored;   // enviar
      final s = e.texto.text.trim();
      if (s.isEmpty) return enter ? KeyEventResult.handled : KeyEventResult.ignored;
      if (aberta && !enderecoValido(s)) {
        _usar(_ops[_alto]);
      } else {
        _esconder();
        if (e.fechar()) widget.aoMudar();
      }
      return KeyEventResult.handled;
    }
    if (t == LogicalKeyboardKey.backspace && e.texto.text.isEmpty && e.itens.isNotEmpty) {
      e.tirar(e.itens.last);
      widget.aoMudar();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Clicar na etiqueta devolve o endereço ao campo, para corrigir.
  void _editar(String s) {
    e.fechar();
    e.tirar(s);
    e.texto.value = TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));
    e.foco.requestFocus();
    widget.aoMudar();
  }

  Widget _etiqueta(String s, Paleta p) {
    final bom = enderecoValido(s);
    final cor = bom ? p.text : p.danger;
    return Tooltip(
      message: bom ? s : '$s — este endereço não está completo. Clique para corrigir.',
      child: Material(
        color: bom ? p.surface : p.danger.withValues(alpha: .10),
        shape: StadiumBorder(side: BorderSide(color: bom ? p.cardBorder : p.danger)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          canRequestFocus: false,
          onTap: () => _editar(s),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 3, 3, 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text(nomeDoEndereco(s), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: cor))),
              const SizedBox(width: 2),
              InkWell(
                customBorder: const CircleBorder(),
                canRequestFocus: false,
                onTap: () {
                  e.tirar(s);
                  widget.aoMudar();
                },
                child: Padding(padding: const EdgeInsets.all(3), child: Icon(Icons.close_rounded, size: 15, color: p.muted, semanticLabel: 'Tirar ${nomeDoEndereco(s)}')),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _lista(BuildContext context) {
    final p = context.pal;
    return Positioned(
      width: 420,
      child: CompositedTransformFollower(
        link: _elo,
        targetAnchor: Alignment.bottomLeft,
        offset: const Offset(0, 4),
        child: TextFieldTapRegion(
          child: Material(
            elevation: 6,
            color: p.card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.cardBorder)),
            clipBehavior: Clip.antiAlias,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, o) in _ops.indexed)
                InkWell(
                  canRequestFocus: false,
                  onTap: () => _usar(o),
                  child: Container(
                    color: i == _alto ? p.primary.withValues(alpha: .10) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(o.curto, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                      if (o.nome.isNotEmpty) Text(o.email, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12.5)),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _lista,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: e.foco.requestFocus,
        child: LayoutBuilder(
          builder: (_, cons) => Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final s in e.itens) _etiqueta(s, p),
            CompositedTransformTarget(
              link: _elo,
              child: SizedBox(
                width: e.itens.isEmpty ? cons.maxWidth : 240.0.clamp(0, cons.maxWidth).toDouble(),
                child: TextField(
                  controller: e.texto,
                  focusNode: e.foco,
                  onChanged: _digitou,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: TextStyle(fontSize: 14, color: p.text),
                  decoration: InputDecoration(
                    filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 7),
                    hintText: e.itens.isEmpty && widget.rotulo == 'Para' ? 'Nome ou endereço de e-mail' : null,
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
