// Ponta a ponta: as chamadas do e-mail do app contra a API REAL, com um servidor de
// correio de teste atrás. Só roda com EMAIL_E2E=1 (API em EMAIL_E2E_API, token em
// EMAIL_E2E_TOKEN).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:conecta_callcenter/api/cliente.dart';
import 'package:conecta_callcenter/telas/email/email_api.dart';
import 'package:conecta_callcenter/telas/email/texto.dart';
import 'package:flutter_test/flutter_test.dart';

final _ligado = Platform.environment['EMAIL_E2E'] == '1';
final _base = Platform.environment['EMAIL_E2E_API'] ?? 'http://127.0.0.1:8953';
/// Um endereço que o servidor de correio de teste aceita.
final _para = Platform.environment['EMAIL_E2E_PARA'] ?? 'bruna@exemplo.com.br';
final _token = Platform.environment['EMAIL_E2E_TOKEN'] ?? 't4';

void main() {
  late EmailApi a;
  late ConfigEmail cfg;
  final marca = 'App ${DateTime.now().millisecondsSinceEpoch}';
  final envio = novoEnvio();
  final arquivo = Uint8List.fromList(List.generate(2500000, (i) => Random(i).nextInt(256)));

  setUpAll(() async {
    if (!_ligado) return;
    a = EmailApi(Api(base: _base, chave: 'nncd_e2e', token: _token));
    cfg = await a.abrir();
  });

  Map<String, Object?> carta(String anexos, {String html = 'Oi, <b>Bruna</b><br>até já'}) => {
        'envio': envio, 'para': _para, 'cc': '', 'cco': '', 'assunto': marca, 'html': html, 'anexos': anexos,
        'assinatura': false, 'modo': 'novo', 'pasta': '', 'uid': 0, 'incluir': false,
      };

  test('abre a caixa da pessoa e recusa a de outra', () async {
    expect(cfg.caixas.single.id, cfg.caixa);
    expect(cfg.maxTotal, greaterThan(1000000));
    final outra = EmailApi(a.api)..caixa = 1;
    await expectLater(outra.pastas(), throwsA(isA<ApiErro>().having((e) => e.status, 'status', 404).having((e) => e.mensagem, 'mensagem', isNotEmpty)));
  }, skip: !_ligado);

  test('pastas, lista e mensagem', () async {
    final (p, _) = await a.pastas();
    expect(p.map((x) => x.papel), containsAll(['entrada', 'enviados', 'rascunhos', 'lixeira']));
    final l = await a.mensagens('INBOX');
    expect(l.itens, isNotEmpty);
    final m = await a.mensagem('INBOX', l.itens.first.uid);
    expect((m.assunto, m.uid), (l.itens.first.assunto, l.itens.first.uid));
    expect(m.html, isNotEmpty);
    expect(m.quando, greaterThan(1700000000));
    final r = await a.carta('responder', 'INBOX', m.uid);
    expect(enderecoValido(r.para), isTrue);
    expect(r.assunto, startsWith('Re: '));
    expect((r.uid, r.pasta, r.incluir), (m.uid, 'INBOX', true));
  }, skip: !_ligado);

  test('estrela liga e desliga; a busca acha', () async {
    final l = await a.mensagens('INBOX');
    final u = l.itens.first.uid;
    await a.marcar('INBOX', [u], 'estrela', true);
    expect((await a.mensagens('INBOX', filtro: {'estrela': true})).itens.map((x) => x.uid), contains(u));
    await a.marcar('INBOX', [u], 'estrela', false);
    expect((await a.mensagens('INBOX')).itens.firstWhere((x) => x.uid == u).estrela, isFalse);
    expect((await a.mensagens('INBOX', filtro: {'q': 'zzz-nao-existe'})).itens, isEmpty);
  }, skip: !_ligado);

  test('rascunho: guarda, reabre igual, guarda de novo sem duplicar', () async {
    expect(await a.rascunho(carta('[]')), matches(RegExp(r'^\d{2}:\d{2}$')));
    await a.rascunho(carta('[]', html: 'Oi, <b>Bruna</b><br>mudei'));
    final d = (await a.pastas()).$1.firstWhere((p) => p.papel == 'rascunhos');
    final l = (await a.mensagens(d.nome)).itens.where((x) => x.assunto == marca).toList();
    expect(l.length, 1);
    final c = await a.carta('rascunho', d.nome, l.single.uid);
    expect((c.envio, c.para, c.assunto, c.doRascunho), (envio, _para, marca, true));
    final t = lerTexto(c.html);
    expect(t.simples, isTrue);
    expect(t.partes.map((p) => p.texto).join(), 'Oi, Bruna\nmudei');
  }, skip: !_ligado);

  test('anexo em partes, envio, e o clique repetido não manda outro', () async {
    final (id, parte) = await a.anexoIniciar('planilha do mês.bin', arquivo.length, '');
    var i = 0;
    while (i < arquivo.length) {
      i = await a.anexoParte(id, i, arquivo.sublist(i, min(arquivo.length, i + parte)));
    }
    final x = await a.anexoConcluir(id);
    expect((x.nome, x.tamanho), ('planilha do mês.bin', arquivo.length));
    final c = carta('["${x.token}"]');
    expect(await a.enviar(c), '');
    // A resposta se perdeu e a pessoa clicou de novo.
    try {
      await a.enviar(c);
    } on ApiErro catch (e) {
      expect(e.tipo, isNot('incerto'));
    }
    final e = (await a.pastas()).$1.firstWhere((p) => p.papel == 'enviados');
    final l = (await a.mensagens(e.nome)).itens.where((m) => m.assunto == marca).toList();
    expect(l.length, 1);
    final m = await a.mensagem(e.nome, l.single.uid);
    final d = Directory.systemTemp.createTempSync('cc_e2e');
    final f = await a.baixar(m.anexos.single.url, File('${d.path}/x.bin'));
    expect(f.readAsBytesSync(), arquivo);
    final eml = await a.baixar(a.original(e.nome, m.uid), File('${d.path}/x.eml'));
    expect(eml.readAsStringSync(), contains('MIME-Version'));
    d.deleteSync(recursive: true);
    // O rascunho saiu junto.
    final r = (await a.pastas()).$1.firstWhere((p) => p.papel == 'rascunhos');
    expect((await a.mensagens(r.nome)).itens.where((m) => m.assunto == marca), isEmpty);
    expect(await a.mover(e.nome, [m.uid], '@lixeira'), contains('Foi para'));
  }, skip: !_ligado);

  test('pasta própria: criar, mudar o nome, excluir', () async {
    final n = 'Teste ${Random().nextInt(99999)} ção';
    final p = await a.pasta('criar', nome: n);
    expect((await a.pastas()).$1.any((x) => x.rotulo == n), isTrue);
    final q = await a.pasta('renomear', pasta: p, nome: '$n 2');
    await a.pasta('excluir', pasta: q);
    expect((await a.pastas()).$1.any((x) => x.rotulo.startsWith(n)), isFalse);
  }, skip: !_ligado);

  test('endereços, ajustes e não lidas', () async {
    expect(await a.enderecos('bru'), isNotEmpty);
    final (_, _, av) = await a.ajustes();
    await a.salvarAviso(!av);
    expect((await a.ajustes()).$3, !av);
    await a.salvarAviso(av);
    final r = await a.api.get('/v1/callapp/email/nao-lidas') as Map;
    expect((r['caixas'] as List).single['id'], cfg.caixa);
  }, skip: !_ligado);
}
