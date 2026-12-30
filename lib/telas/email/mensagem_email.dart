// A mensagem aberta: barra de ações, cabeçalho, corpo, anexos e as respostas.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../tema.dart';
import '../../widgets/comum.dart';
import '../atendimento/ui.dart' show salvarEAbrir;
import 'corpo.dart';
import 'email_api.dart';
import 'pecas.dart';

/// O que a pessoa pediu na mensagem (a tela da lista executa).
enum AcaoEmail { responder, todos, encaminhar, arquivar, mover, spam, naoSpam, excluir, naoLida, estrela, fechar }

class LeituraEmail extends StatefulWidget {
  final EmailApi api;
  final ConfigEmail cfg;
  final MensagemEmail m;
  final String papel, pasta;
  final void Function(AcaoEmail a) aoAgir;
  final void Function(String mailto) aoEscrever;

  /// Mostrar as imagens da internet desta mensagem (`sempre` = também nas próximas do remetente).
  final Future<void> Function(bool sempre) aoMostrarImagens;
  const LeituraEmail(this.api, this.cfg, this.m, {super.key, required this.papel, required this.pasta, required this.aoAgir, required this.aoEscrever, required this.aoMostrarImagens});

  @override
  State<LeituraEmail> createState() => _LeituraEmailState();
}

class _LeituraEmailState extends State<LeituraEmail> {
  bool _detalhes = false, _resumindo = false, _mostrando = false;
  String _resumo = '';
  MensagemEmail get m => widget.m;

  Future<void> _resumir() async {
    setState(() => _resumindo = true);
    try {
      final r = await widget.api.ia({'acao': 'resumir', 'pasta': widget.pasta, 'uid': m.uid});
      if (mounted) setState(() => _resumo = (r['texto'] ?? '').toString());
    } catch (e) {
      if (mounted) avisar(context, erroDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _resumindo = false);
    }
  }

  Future<void> _imagens(bool sempre) async {
    setState(() => _mostrando = true);
    try {
      await widget.aoMostrarImagens(sempre);
    } finally {
      if (mounted) setState(() => _mostrando = false);
    }
  }

  Widget _barra() {
    final f = widget.aoAgir, pp = widget.papel;
    Widget sep() => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 6), color: context.pal.cardBorder);
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.pal.cardBorder))),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              if (pp != 'rascunhos') ...[
                BotaoIcone(Icons.reply_rounded, 'Responder', () => f(AcaoEmail.responder)),
                if (m.paraVarios) BotaoIcone(Icons.reply_all_rounded, 'Responder a todos', () => f(AcaoEmail.todos)),
                BotaoIcone(Icons.forward_rounded, 'Encaminhar', () => f(AcaoEmail.encaminhar)),
                sep(),
              ],
              if (pp != 'arquivo') BotaoIcone(Icons.archive_outlined, 'Arquivar', () => f(AcaoEmail.arquivar)),
              BotaoIcone(Icons.drive_file_move_outlined, 'Mover para…', () => f(AcaoEmail.mover)),
              if (pp == 'spam')
                BotaoIcone(Icons.inbox_outlined, 'Não é spam', () => f(AcaoEmail.naoSpam))
              else if (pp != 'enviados' && pp != 'rascunhos')
                BotaoIcone(Icons.report_gmailerrorred_outlined, 'É spam', () => f(AcaoEmail.spam)),
              BotaoIcone(Icons.delete_outline_rounded, pp == 'lixeira' || pp == 'spam' ? 'Apagar de vez' : 'Excluir', () => f(AcaoEmail.excluir)),
              sep(),
              BotaoIcone(Icons.mark_email_unread_outlined, 'Marcar como não lida', () => f(AcaoEmail.naoLida)),
              BotaoIcone(m.estrela ? Icons.star_rounded : Icons.star_border_rounded, m.estrela ? 'Tirar a estrela' : 'Pôr estrela', () => f(AcaoEmail.estrela), cor: m.estrela ? const Color(0xFFD98A00) : null),
              BotaoIcone(Icons.download_rounded, 'Baixar a mensagem como arquivo (.eml)',
                  () => salvarEAbrir(context, '${_nomeArquivo(m.assunto)}.eml', (d) => widget.api.baixar(widget.api.original(widget.pasta, m.uid), d))),
            ]),
          ),
        ),
        BotaoIcone(Icons.close_rounded, 'Fechar a mensagem', () => f(AcaoEmail.fechar)),
      ]),
    );
  }

  static String _nomeArquivo(String s) {
    final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? 'mensagem' : (t.length > 80 ? t.substring(0, 80).trim() : t);
  }

  Widget _pessoas(String rotulo, List<PessoaEmail> l) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 104, child: Text(rotulo, style: TextStyle(color: p.muted, fontSize: 13))),
        Expanded(child: SelectableText(l.map((x) => x.inteiro).join(', '), style: const TextStyle(fontSize: 13))),
      ]),
    );
  }

  Widget _cabecalho() {
    final p = context.pal;
    final dest = [...m.todos, ...m.cc];
    final resumo = dest.isEmpty ? '(ninguém à vista)' : dest.take(3).map((x) => x.curto).join(', ') + (dest.length > 3 ? ' e mais ${dest.length - 3}' : '');
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Avatar(nome: iniciaisDe(m.de.curto), tam: 40),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Flexible(child: Text(m.de.curto, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))),
            const SizedBox(width: 8),
            if (m.de.nome.isNotEmpty) Flexible(child: Text(m.de.email, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 13))),
          ]),
          InkWell(
            onTap: () => setState(() => _detalhes = !_detalhes),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text('para $resumo', overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 13))),
                Icon(_detalhes ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: p.muted),
              ]),
            ),
          ),
          if (_detalhes) ...[
            _pessoas('De', [m.de]),
            if (m.todos.isNotEmpty) _pessoas('Para', m.todos),
            if (m.cc.isNotEmpty) _pessoas('Cc', m.cc),
            if (m.cco.isNotEmpty) _pessoas('Cco', m.cco),
            if (m.responder.isNotEmpty) _pessoas('Responder para', m.responder),
          ],
        ]),
      ),
      const SizedBox(width: 10),
      Text(quandoEmail(m.quando, inteiro: true), style: TextStyle(color: p.muted, fontSize: 13)),
    ]);
  }

  Widget _anexo(AnexoEmail a) {
    final p = context.pal;
    final ext = RegExp(r'\.([A-Za-z0-9]{1,4})$').firstMatch(a.nome)?.group(1)?.toUpperCase() ?? 'ARQ';
    final foto = a.imagem && a.ver != null && a.tamanho < 6000000;
    void baixar() => unawaited(salvarEAbrir(context, a.nome, (d) => widget.api.baixar(a.url, d)));
    return Tooltip(
      message: foto ? 'Ver ${a.nome}' : 'Baixar e abrir ${a.nome}',
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.cardBorder)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: foto ? () => _ver(a) : baixar,
          child: SizedBox(
            width: 268,
            height: 58,
            child: Row(children: [
              SizedBox(
                width: 58,
                height: 58,
                child: foto
                    ? Image(image: ResizeImage(CorpoEmail.imagem(_url(a.ver!), widget.api.api.cabecalhos()), width: 160, policy: ResizeImagePolicy.fit), fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined))
                    : Container(color: p.primary.withValues(alpha: .10), alignment: Alignment.center, child: Text(ext, style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 12.5))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.nome, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text(tamanhoEmail(a.tamanho), style: TextStyle(color: p.muted, fontSize: 12.5)),
                ]),
              ),
              BotaoIcone(Icons.download_rounded, 'Baixar ${a.nome}', baixar),
              const SizedBox(width: 4),
            ]),
          ),
        ),
      ),
    );
  }

  String _url(String u) => '${widget.api.api.base}${EmailApi.caminho(u)}';

  void _ver(AnexoEmail a) => showDialog<void>(
        context: context,
        builder: (d) => CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(d)},
          child: Dialog(
            insetPadding: const EdgeInsets.all(28),
            backgroundColor: const Color(0xFF15171B),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                child: Row(children: [
                  Expanded(child: Text(a.nome, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                  TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => salvarEAbrir(context, a.nome, (x) => widget.api.baixar(a.url, x)),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Baixar')),
                  BotaoIcone(Icons.close_rounded, 'Fechar', () => Navigator.pop(d), cor: Colors.white),
                ]),
              ),
              Expanded(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(
                    child: Image(
                      image: CorpoEmail.imagem(_url(a.ver!), widget.api.api.cabecalhos()),
                      fit: BoxFit.contain,
                      loadingBuilder: (_, w, p) => p == null ? w : const Center(child: CircularProgressIndicator(color: Colors.white)),
                      errorBuilder: (_, __, ___) => const Text('Não consegui abrir a imagem. Use Baixar.', style: TextStyle(color: Colors.white)),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final por = m.por;
    return Column(children: [
      _barra(),
      Expanded(
        child: ListView(key: ValueKey('msg-${widget.pasta}-${m.uid}'), padding: const EdgeInsets.fromLTRB(22, 18, 22, 26), children: [
          SelectableText(m.assunto.isEmpty ? '(sem assunto)' : m.assunto, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, height: 1.25)),
          const SizedBox(height: 14),
          _cabecalho(),
          const SizedBox(height: 14),
          if (por != null) FaixaAviso(Icons.done_all_rounded, 'Respondida por ${por.nome}, ${quandoEmail(por.quando, inteiro: true)}.'),
          if (m.responder.isNotEmpty && !m.lista)
            FaixaAviso(Icons.info_outline_rounded, 'A resposta vai para ${m.responder.map((x) => x.email).join(', ')}, e não para quem mandou.'),
          if (m.bloqueadas > 0)
            FaixaAviso(Icons.hide_image_outlined, 'Imagens da internet escondidas. Mostrar pode avisar quem mandou que você abriu.', acoes: [
              TextButton(onPressed: _mostrando ? null : () => _imagens(false), child: const Text('Mostrar')),
              if (m.de.email.isNotEmpty) TextButton(onPressed: _mostrando ? null : () => _imagens(true), child: const Text('Sempre deste remetente')),
            ]),
          if (widget.cfg.ia)
            _resumo.isEmpty
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextButton.icon(
                        onPressed: _resumindo ? null : _resumir,
                        icon: _resumindo ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome_outlined, size: 18),
                        label: Text(_resumindo ? 'Lendo a mensagem…' : 'Resumir'),
                      ),
                    ),
                  )
                : Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.cardBorder)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Resumo da IA', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      const SizedBox(height: 4),
                      SelectableText(_resumo, style: const TextStyle(fontSize: 14, height: 1.5)),
                      const SizedBox(height: 6),
                      Text('Confira na mensagem antes de decidir algo por aqui.', style: TextStyle(color: p.muted, fontSize: 12.5)),
                    ]),
                  ),
          Container(
            // A borda por cima: por baixo, o fundo branco do e-mail comeria os cantos.
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
            foregroundDecoration: BoxDecoration(border: Border.all(color: p.cardBorder), borderRadius: BorderRadius.circular(8)),
            clipBehavior: Clip.antiAlias,
            child: CorpoEmail(widget.api.api, m.html, m.css, aoEscrever: widget.aoEscrever),
          ),
          if (m.cortado)
            const Padding(padding: EdgeInsets.only(top: 10), child: FaixaAviso(Icons.info_outline_rounded, 'A mensagem é muito grande e foi mostrada em parte. Baixe o arquivo .eml para ver inteira.')),
          if (m.anexos.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(m.anexos.length == 1 ? '1 anexo' : '${m.anexos.length} anexos', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [for (final a in m.anexos) _anexo(a)]),
          ],
          if (widget.papel != 'rascunhos') ...[
            const SizedBox(height: 18),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: () => widget.aoAgir(AcaoEmail.responder), icon: const Icon(Icons.reply_rounded, size: 18), label: const Text('Responder')),
              if (m.paraVarios) OutlinedButton.icon(onPressed: () => widget.aoAgir(AcaoEmail.todos), icon: const Icon(Icons.reply_all_rounded, size: 18), label: const Text('Responder a todos')),
              OutlinedButton.icon(onPressed: () => widget.aoAgir(AcaoEmail.encaminhar), icon: const Icon(Icons.forward_rounded, size: 18), label: const Text('Encaminhar')),
            ]),
          ],
        ]),
      ),
    ]);
  }
}

/// O nome sem os sinais do começo (a inicial de `"Contas" <x@y>` é C).
String iniciaisDe(String s) {
  final t = s.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
  return t.isEmpty ? '?' : t.substring(0, min(t.length, 2));
}
