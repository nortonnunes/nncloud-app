// Peças das telas do e-mail: botão de ícone, perguntas e os ícones das pastas.
import 'package:flutter/material.dart';

import '../../servicos/controle.dart';
import '../../tema.dart';
import '../../widgets/comum.dart' show erroDe;

IconData iconePasta(String papel) => switch (papel) {
      'entrada' => Icons.inbox_outlined,
      'enviados' => Icons.send_outlined,
      'rascunhos' => Icons.edit_note_rounded,
      'arquivo' => Icons.archive_outlined,
      'spam' => Icons.report_gmailerrorred_outlined,
      'lixeira' => Icons.delete_outline_rounded,
      _ => Icons.folder_outlined,
    };

class BotaoIcone extends StatelessWidget {
  final IconData icone;
  final String dica;
  final VoidCallback? onTap;
  final bool ligado;
  final Color? cor;
  final double tam;
  const BotaoIcone(this.icone, this.dica, this.onTap, {super.key, this.ligado = false, this.cor, this.tam = 20});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return IconButton(
      tooltip: dica,
      onPressed: onTap,
      isSelected: ligado,
      icon: Icon(icone, size: tam),
      color: cor ?? (ligado ? p.primary : p.text.withValues(alpha: .8)),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: const EdgeInsets.all(6),
      style: IconButton.styleFrom(
        backgroundColor: ligado ? p.primary.withValues(alpha: .12) : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

/// Pergunta de sim ou não. Fechar vale "não".
Future<bool> perguntar(BuildContext context, String titulo, {String? texto, required String sim, bool perigo = false, String nao = 'Cancelar'}) async {
  final p = context.pal;
  return await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(titulo),
          content: texto == null ? null : SizedBox(width: 440, child: Text(texto)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(nao)),
            FilledButton(
              autofocus: true,
              style: perigo ? FilledButton.styleFrom(backgroundColor: p.danger, foregroundColor: tintaSobre(p.danger)) : null,
              onPressed: () => Navigator.pop(d, true),
              child: Text(sim),
            ),
          ],
        ),
      ) ??
      false;
}

/// Antes de sair da conta ou do app: guarda em Rascunhos o e-mail que estava sendo
/// escrito. Falso = a pessoa preferiu ficar.
Future<bool> guardarAntesDeSair(BuildContext context, Controle c) async {
  final g = c.guardarEmail;
  if (g == null) return true;
  try {
    await g();
    return true;
  } catch (e) {
    if (!context.mounted) return true;
    return perguntar(context, 'O e-mail que você escrevia não foi para Rascunhos',
        texto: '${erroDe(e)}\n\nSe você sair agora, o texto fica neste computador e o app oferece de volta quando você entrar. Os anexos precisam ser postos de novo.', sim: 'Sair assim', nao: 'Ficar');
  }
}

Future<void> informar(BuildContext context, String titulo, String texto) => showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(titulo),
        content: SizedBox(width: 440, child: SelectableText(texto)),
        actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(d), child: const Text('Entendi'))],
      ),
    );

/// Pede um texto curto (nome de pasta). Nulo = desistiu ou deixou em branco.
Future<String?> pedirTexto(BuildContext context, String titulo, {String rotulo = 'Nome', String valor = '', required String sim}) async {
  final r = await showDialog<String>(context: context, builder: (_) => _Pedir(titulo, rotulo, valor, sim));
  final t = (r ?? '').trim();
  return t.isEmpty ? null : t;
}

class _Pedir extends StatefulWidget {
  final String titulo, rotulo, valor, sim;
  const _Pedir(this.titulo, this.rotulo, this.valor, this.sim);
  @override
  State<_Pedir> createState() => _PedirState();
}

class _PedirState extends State<_Pedir> {
  late final _t = TextEditingController(text: widget.valor)..selection = TextSelection(baseOffset: 0, extentOffset: widget.valor.length);

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.titulo),
        content: SizedBox(
          width: 380,
          child: TextField(controller: _t, autofocus: true, maxLength: 80, decoration: InputDecoration(labelText: widget.rotulo, counterText: ''), onSubmitted: (v) => Navigator.pop(context, v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, _t.text), child: Text(widget.sim)),
        ],
      );
}

/// Uma lista de opções (a pasta de destino).
Future<T?> escolher<T>(BuildContext context, String titulo, List<(T valor, String rotulo, IconData icone)> opcoes) => showDialog<T>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text(titulo),
        children: [
          for (final o in opcoes)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, o.$1),
              child: SizedBox(
                width: 320,
                child: Row(children: [
                  Icon(o.$3, size: 20, color: context.pal.muted),
                  const SizedBox(width: 12),
                  Expanded(child: Text(o.$2, overflow: TextOverflow.ellipsis)),
                ]),
              ),
            ),
        ],
      ),
    );

/// A faixa de aviso dentro da mensagem ou da tela de escrever.
class FaixaAviso extends StatelessWidget {
  final IconData icone;
  final String texto;
  final List<Widget> acoes;
  final bool erro;
  const FaixaAviso(this.icone, this.texto, {super.key, this.acoes = const [], this.erro = false});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final cor = erro ? p.danger : p.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(color: cor.withValues(alpha: .09), borderRadius: BorderRadius.circular(10), border: Border.all(color: cor.withValues(alpha: .28))),
      child: Row(children: [
        Icon(icone, size: 19, color: cor),
        const SizedBox(width: 10),
        Expanded(child: Text(texto, style: TextStyle(fontSize: 13.5, color: p.text))),
        ...acoes,
      ]),
    );
  }
}
