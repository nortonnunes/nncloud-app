// O e-mail novo: o número no topo e o aviso, com a aba fechada, minimizado ou na bandeja.
//
// Uma consulta por minuto (25 s com a aba E-mail aberta), e só para quem tem caixa
// (`webmail.tem` no `/eu`; servidor antigo não manda, e o ícone não aparece).
//
// O que muda de uma leitura para a outra decide tudo: a `marca` da caixa (chegou ou saiu
// mensagem) e as não lidas. A PRIMEIRA leitura só guarda: quem abre o app não recebe um
// aviso do que já estava lá. ⚠️ O aviso diz quem mandou, nunca o assunto.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/cliente.dart';
import '../config.dart';
import 'alertas.dart';

class LeituraCaixa {
  final int id, novas;
  final String nome, marca, de;
  const LeituraCaixa(this.id, this.nome, this.novas, this.marca, this.de);
  factory LeituraCaixa.de_(Map m) => LeituraCaixa((m['id'] as num?)?.toInt() ?? 0, (m['nome'] ?? '').toString(), (m['novas'] as num?)?.toInt() ?? 0,
      (m['marca'] ?? '').toString(), (m['de'] ?? '').toString());
  LeituraCaixa com(int n) => LeituraCaixa(id, nome, n, marca, de);
}

class VigiaEmail extends ChangeNotifier {
  final Api api;
  final Alertas alertas;
  VigiaEmail(this.api, this.alertas);

  /// Esta pessoa abre alguma caixa? (sem isso, não há ícone, aba nem consulta)
  bool tem = false;
  int total = 0;

  /// A caixa que mudou no servidor (a tela relê a lista). Muda a cada vez.
  final mudou = ValueNotifier<(int caixa, int vez)>((0, 0));
  int _vez = 0;

  List<LeituraCaixa>? _ultima;
  final Map<int, (int novas, DateTime em)> _daTela = {};
  Timer? _t;
  bool _ligado = false, _ocupado = false;

  /// A caixa aberta com a aba E-mail à vista (0 = nenhuma).
  int _naTela = 0;
  int get naTela => _naTela;
  set naTela(int v) {
    if (v == _naTela) return;
    _naTela = v;
    if (v > 0) alertas.fecharEmail(v);
    if (_ligado) _agendar();
  }

  void definirTem(bool v) {
    if (v == tem) return;
    tem = v;
    if (!v) {
      total = 0;
      _ultima = null;
    }
    if (_ligado && v) unawaited(conferir());
    _agendar();
    notifyListeners();
  }

  void ligar() {
    _ligado = true;
    if (tem) unawaited(conferir());
    _agendar();
  }

  void parar() {
    _ligado = false;
    _t?.cancel();
  }

  /// Saiu da conta: nada disto vale para a próxima pessoa.
  void limpar() {
    parar();
    tem = false;
    total = 0;
    _ultima = null;
    _daTela.clear();
    _naTela = 0;
    notifyListeners();
  }

  void _agendar() {
    _t?.cancel();
    if (!_ligado || !tem) return;
    _t = Timer.periodic(_naTela > 0 ? AppConfig.cicloEmailAberto : AppConfig.cicloEmail, (_) => conferir());
  }

  /// A tela acabou de ler a caixa: o número dela vale mais que uma consulta a caminho.
  void daTela(int caixa, int novas, {DateTime? agora}) {
    _daTela[caixa] = (novas, agora ?? DateTime.now());
    final u = _ultima;
    if (u == null) return;
    _ultima = [for (final c in u) c.id == caixa ? c.com(novas) : c];
    _somar();
  }

  void _somar() {
    final n = (_ultima ?? const []).fold<int>(0, (s, c) => s + c.novas);
    if (n == total) return;
    total = n;
    notifyListeners();
  }

  Future<void> conferir() async {
    if (_ocupado || !tem) return;
    _ocupado = true;
    try {
      final r = await api.get('/v1/callapp/email/nao-lidas', q: {if (_naTela > 0) 'tela': '$_naTela'});
      if (r is Map && tem) receber(r);
    } catch (_) {
      // sem rede ou servidor ocupado: a próxima volta tenta
    } finally {
      _ocupado = false;
    }
  }

  /// Compara com a leitura anterior. Devolve as caixas em que chegou e-mail e houve aviso.
  @visibleForTesting
  List<int> receber(Map r, {DateTime? agora}) {
    final h = agora ?? DateTime.now();
    final novo = [for (final x in (r['caixas'] as List? ?? const [])) if (x is Map) LeituraCaixa.de_(x)].map((c) {
      final t = _daTela[c.id];
      return t != null && h.difference(t.$2) < const Duration(seconds: 15) ? c.com(t.$1) : c;
    }).toList();
    final antes = _ultima;
    _ultima = novo;
    final avisadas = <int>[];
    if (antes != null) {
      for (final c in novo) {
        final a = antes.where((x) => x.id == c.id).firstOrNull;
        if (a == null || (a.marca == c.marca && a.novas == c.novas)) continue;
        mudou.value = (c.id, ++_vez);
        if (a.marca != c.marca && c.novas > a.novas && r['aviso'] == true) {
          final f = alertas.chegouEmail(c.id, de: c.de, caixaNome: novo.length > 1 ? c.nome : '', quantas: c.novas - a.novas, naTela: _naTela == c.id);
          if (f != 'nada') avisadas.add(c.id);
        }
      }
    }
    _somar();
    return avisadas;
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }
}
