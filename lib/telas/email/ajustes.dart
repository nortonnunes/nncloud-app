// Os ajustes do e-mail: resposta automática, assinatura, aviso e imagens sempre mostradas.
import 'package:flutter/material.dart';

import '../../tema.dart';
import '../../widgets/comum.dart';
import 'email_api.dart';
import 'pecas.dart';

class AjustesEmail extends StatefulWidget {
  final EmailApi api;
  final ConfigEmail cfg;
  final AusenciaEmail ausencia;
  final List<String> remetentes;
  final bool aviso;

  /// A assinatura mudou (a tela de escrever mostra a nova).
  final VoidCallback aoMudarAssinatura;
  const AjustesEmail(this.api, this.cfg, this.ausencia, this.remetentes, this.aviso, {super.key, required this.aoMudarAssinatura});

  @override
  State<AjustesEmail> createState() => _AjustesEmailState();
}

class _AjustesEmailState extends State<AjustesEmail> {
  late final AusenciaEmail _a = widget.ausencia;
  late final _assunto = TextEditingController(text: _a.assunto), _texto = TextEditingController(text: _a.texto);
  late final _ass = TextEditingController(text: widget.cfg.assinatura.texto);
  late bool _auto = widget.cfg.assinatura.auto, _aviso = widget.aviso;
  late final List<String> _rem = [...widget.remetentes];
  bool _ocupado = false;
  String _msgAus = '', _msgAss = '';
  bool _erroAus = false, _erroAss = false;

  @override
  void dispose() {
    _assunto.dispose();
    _texto.dispose();
    _ass.dispose();
    super.dispose();
  }

  Future<void> _salvarAusencia() async {
    setState(() {
      _ocupado = true;
      _msgAus = 'Salvando…';
      _erroAus = false;
    });
    try {
      _a
        ..assunto = _assunto.text
        ..texto = _texto.text;
      final on = await widget.api.salvarAusencia(_a);
      _msgAus = on ? 'Resposta automática ligada.' : 'Resposta automática desligada.';
    } catch (e) {
      _msgAus = erroDe(e);
      _erroAus = true;
    }
    if (mounted) setState(() => _ocupado = false);
  }

  Future<void> _salvarAssinatura() async {
    setState(() {
      _ocupado = true;
      _msgAss = 'Salvando…';
      _erroAss = false;
    });
    try {
      widget.cfg.assinatura = await widget.api.salvarAssinatura(_ass.text, _auto);
      _msgAss = 'Assinatura salva.';
      widget.aoMudarAssinatura();
    } catch (e) {
      _msgAss = erroDe(e);
      _erroAss = true;
    }
    if (mounted) setState(() => _ocupado = false);
  }

  Future<void> _mudarAviso(bool v) async {
    setState(() => _aviso = v);
    try {
      await widget.api.salvarAviso(v);
      widget.cfg.aviso = v;
    } catch (e) {
      if (!mounted) return;
      setState(() => _aviso = !v);
      avisar(context, erroDe(e), erro: true);
    }
  }

  Future<void> _tirar(String r) async {
    try {
      await widget.api.imagensSempre(r, false);
      if (mounted) setState(() => _rem.remove(r));
    } catch (e) {
      if (mounted) avisar(context, erroDe(e), erro: true);
    }
  }

  Widget _titulo(String t, [String? dica]) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
          if (dica != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(dica, style: TextStyle(color: context.pal.muted, fontSize: 13))),
        ]),
      );

  Widget _caixa(bool v, String t, ValueChanged<bool> f) => CheckboxListTile(
        value: v, onChanged: (x) => f(x ?? false), title: Text(t, style: const TextStyle(fontSize: 14)), dense: true, contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
        visualDensity: VisualDensity.compact);

  Widget _pe(String rotulo, VoidCallback f, String msg, bool erro) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          FilledButton(onPressed: _ocupado ? null : f, child: Text(rotulo)),
          const SizedBox(width: 12),
          Expanded(child: Text(msg, style: TextStyle(fontSize: 13.5, color: erro ? context.pal.danger : context.pal.text))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    const vao = Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Divider(height: 1));
    return AlertDialog(
      title: Row(children: [const Expanded(child: Text('Ajustes do e-mail')), BotaoIcone(Icons.close_rounded, 'Fechar', () => Navigator.pop(context))]),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _titulo('Resposta automática', 'Quem escrever para ${widget.cfg.atual.endereco} recebe esta mensagem, uma vez por dia. Funciona com o app fechado.'),
            _caixa(_a.ativa, 'Responder sozinho', (v) => setState(() => _a.ativa = v)),
            if (_a.ativa) ...[
              const SizedBox(height: 6),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: CampoData('Começa em', _a.inicio, (v) => setState(() => _a.inicio = v), ajuda: 'Em branco: já.')),
                const SizedBox(width: 12),
                Expanded(child: CampoData('Último dia', _a.fim, (v) => setState(() => _a.fim = v), ajuda: 'Em branco: até você desligar.')),
              ]),
              const SizedBox(height: 10),
              TextField(controller: _assunto, maxLength: 150, decoration: const InputDecoration(labelText: 'Assunto', hintText: 'Em branco: o assunto de quem escreveu', counterText: '')),
              const SizedBox(height: 10),
              TextField(controller: _texto, minLines: 4, maxLines: 8, maxLength: 2000, decoration: const InputDecoration(labelText: 'Mensagem', alignLabelWithHint: true, counterText: '')),
            ],
            _pe('Salvar resposta automática', _salvarAusencia, _msgAus, _erroAus),
            vao,
            _titulo('Assinatura', 'É a mesma dos chamados e do e-mail no site.'),
            TextField(controller: _ass, minLines: 3, maxLines: 7, maxLength: 1000, decoration: const InputDecoration(labelText: 'Texto', alignLabelWithHint: true, counterText: '')),
            _caixa(_auto, 'Incluir em todo e-mail novo', (v) => setState(() => _auto = v)),
            _pe('Salvar assinatura', _salvarAssinatura, _msgAss, _erroAss),
            vao,
            _titulo('Aviso de e-mail novo'),
            _caixa(_aviso, 'Avisar quando chegar mensagem na Entrada', _mudarAviso),
            Text('O aviso diz quem mandou, sem o assunto. O som e o quadro no canto seguem o que você escolheu no menu da sua conta.', style: TextStyle(color: p.muted, fontSize: 13)),
            if (_rem.isNotEmpty) ...[
              vao,
              _titulo('Imagens sempre mostradas', 'Os remetentes em que você escolheu mostrar sempre as imagens.'),
              for (final r in _rem) Row(children: [Expanded(child: Text(r, overflow: TextOverflow.ellipsis)), TextButton(onPressed: () => _tirar(r), child: const Text('Tirar'))]),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Uma data (`aaaa-mm-dd` por dentro, dd/mm/aaaa na tela), que pode ficar em branco.
class CampoData extends StatelessWidget {
  final String rotulo, valor;
  final ValueChanged<String> aoMudar;
  final String? ajuda;
  const CampoData(this.rotulo, this.valor, this.aoMudar, {super.key, this.ajuda});

  @override
  Widget build(BuildContext context) {
    final d = DateTime.tryParse(valor);
    String dd(int n) => n.toString().padLeft(2, '0');
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        final h = DateTime.now();
        final r = await showDatePicker(context: context, initialDate: d ?? h, firstDate: DateTime(2000), lastDate: DateTime(h.year + 5));
        if (r != null) aoMudar('${r.year}-${dd(r.month)}-${dd(r.day)}');
      },
      child: InputDecorator(
        isEmpty: d == null,
        decoration: InputDecoration(
          labelText: rotulo,
          helperText: ajuda,
          suffixIcon: d == null ? const Icon(Icons.calendar_today_outlined, size: 18) : BotaoIcone(Icons.close_rounded, 'Limpar', () => aoMudar(''), tam: 17),
        ),
        child: d == null ? null : Text('${dd(d.day)}/${dd(d.month)}/${d.year}'),
      ),
    );
  }
}
