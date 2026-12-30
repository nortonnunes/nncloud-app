// A tela de e-mail, com o servidor de mentira (test/apoio_email.dart): ler, responder,
// escrever, anexar, mover, e as imagens claro/escuro.
//   flutter test test/email_test.dart --update-goldens
import 'dart:io';

import 'package:conecta_callcenter/servicos/atualizacao.dart';
import 'package:conecta_callcenter/servicos/controle.dart';
import 'package:conecta_callcenter/servicos/notificacoes.dart';
import 'package:conecta_callcenter/telas/casca.dart';
import 'package:conecta_callcenter/telas/email/escrever.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'apoio_email.dart';
import 'telas_test.dart' show app, fontes;

Future<void> _espera(WidgetTester t, [int ms = 150]) async {
  await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 350));
}

Future<Controle> _abre(WidgetTester t, ServidorEmail s, {double larg = 1440, bool escuro = false}) async {
  t.view.physicalSize = Size(larg, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  imagensLocais();
  final c = (await t.runAsync(() => controleEmail(s, escuro: escuro)))!;
  Casca.aba.value = 5;
  Casca.caixaPedida.value = 0;
  await t.pumpWidget(app(c, escuro ? Brightness.dark : Brightness.light, Casca(c, Atualizador(c, c.arm, Notificacoes()), aoMinimizar: () async {})));
  await _espera(t);
  await _espera(t);
  return c;
}

Future<void> _fecha(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
}

Finder _dica(String s) => find.byTooltip(s);
Finder _campo(int i) => find.descendant(of: find.byType(EscreverEmail), matching: find.byType(TextField)).at(i);
Future<void> _toca(WidgetTester t, Finder f) async {
  // Rola só o que está fora da vista (senão a lista andaria a cada toque).
  if (f.hitTestable().evaluate().isEmpty) await t.ensureVisible(f.first);
  await t.tap(f.first);
  await _espera(t, 60);
}

void main() {
  setUpAll(() async {
    await fontes();
    await initializeDateFormatting('pt_BR');
  });

  testWidgets('abre a caixa, lê e marca como lida', (t) async {
    final s = ServidorEmail();
    final c = await _abre(t, s);
    expect(find.text('Mariana Vasconcelos'), findsOneWidget);
    expect(find.text('Entrada'), findsWidgets);
    expect(c.email.total, 5, reason: '3 na minha caixa e 2 na compartilhada');
    await _toca(t, find.text('Mariana Vasconcelos'));
    expect(s.de('/mensagem').single.d, containsPair('uid', '64'));
    expect(find.textContaining('fechar o mês até sexta', findRichText: true), findsWidgets);
    expect(c.email.total, 4);
    await _fecha(t);
  });

  testWidgets('imagens escondidas, mostrar, e o link que engana', (t) async {
    final s = ServidorEmail();
    await _abre(t, s);
    await _toca(t, find.text('Ofertas de fim de ano'));
    expect(find.textContaining('Imagens da internet escondidas'), findsOneWidget);
    expect(imagensPedidas, isEmpty);
    await _toca(t, find.text('Mostrar'));
    expect(s.de('/mensagem').last.d['imagens'], '1');
    expect(imagensPedidas.single, startsWith('http://teste/v1/callapp/email/imagem?u='));
    expect(find.textContaining('Imagens da internet escondidas'), findsNothing);
    // O endereço escrito é um, o destino é outro.
    final l = find.textContaining('https://www.loja-exemplo.com/ofertas', findRichText: true).last;
    await t.tapAt(t.getTopLeft(l) + const Offset(30, 8));
    await _espera(t);
    expect(find.textContaining('golpe.exemplo.net'), findsWidgets);
    await _fecha(t);
  });

  testWidgets('responder: para quem vai, o texto formatado e um envio só', (t) async {
    final s = ServidorEmail();
    await _abre(t, s);
    await _toca(t, find.text('Mariana Vasconcelos'));
    await _toca(t, _dica('Responder'));
    expect(s.de('/escrever').single.d['modo'], 'responder');
    expect(find.text('Mariana Vasconcelos'), findsWidgets);
    final e = t.state<EscreverEmailState>(find.byType(EscreverEmail));
    expect(e.sujo, isFalse, reason: 'abrir uma resposta não é mudança');
    final corpo = find.descendant(of: find.byType(EscreverEmail), matching: find.byWidgetPredicate((w) => w is TextField && w.maxLines == null));
    await t.enterText(corpo, 'Olá!\nJá foi feito.');
    await t.pump();
    expect(e.sujo, isTrue);
    await _toca(t, find.text('Enviar'));
    final p = s.de('/enviar').single.d;
    expect(p['para'], 'Mariana Vasconcelos <mariana@operadora-exemplo.com.br>');
    expect(p['html'], 'Olá!<br>Já foi feito.');
    expect((p['modo'], p['uid'], p['incluir'], p['assinatura']), ('responder', '64', '1', '1'));
    expect(p['envio'], matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(find.byType(EscreverEmail), findsNothing);
    expect(find.text('E-mail enviado.'), findsOneWidget);
    expect(s.enviados, 1);
    await _fecha(t);
  });

  testWidgets('escrever: sugestão, endereço errado, sem assunto, Cc e lista', (t) async {
    final s = ServidorEmail();
    await _abre(t, s);
    await _toca(t, find.text('Escrever'));
    await _toca(t, find.text('Enviar'));
    expect(find.text('Diga para quem vai o e-mail.'), findsOneWidget);
    await t.enterText(_campo(0), 'bru');
    await t.pump(const Duration(milliseconds: 250));
    await _espera(t);
    expect(find.text('Bruna Alves'), findsOneWidget);
    await t.tap(find.text('Bruna Alves'));
    await _espera(t);
    expect(find.text('Bruno Lima'), findsNothing);
    await t.enterText(_campo(0), 'rui@');
    await _toca(t, find.text('Enviar'));
    expect(find.textContaining('Confira o endereço "rui@"'), findsOneWidget);
    expect(s.enviados, 0);
    await _toca(t, find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Tirar rui@'));
    await t.enterText(find.descendant(of: find.byType(EscreverEmail), matching: find.byWidgetPredicate((w) => w is TextField && w.maxLines == null)), 'Segue em anexo.');
    await _toca(t, find.text('Enviar'));
    expect(find.text('Enviar sem assunto?'), findsOneWidget);
    await _toca(t, find.text('Cancelar'));
    expect(s.enviados, 0);
    await t.enterText(find.descendant(of: find.byType(EscreverEmail), matching: find.byWidgetPredicate((w) => w is TextField && w.maxLength == 500)), 'Nota');
    await _toca(t, find.text('Enviar'));
    expect(find.text('Faltou o anexo?'), findsOneWidget);
    await _toca(t, find.text('Enviar assim'));
    expect(s.de('/enviar').single.d['para'], 'Bruna Alves <bruna@empresa.com.br>');
    await _fecha(t);
  });

  testWidgets('envio incerto trava o botão; sem rede deixa tentar com o mesmo número', (t) async {
    final s = ServidorEmail();
    await _abre(t, s);
    await _toca(t, find.text('Escrever'));
    await t.enterText(_campo(0), 'rui@exemplo.com,');
    await t.enterText(find.descendant(of: find.byType(EscreverEmail), matching: find.byWidgetPredicate((w) => w is TextField && w.maxLength == 500)), 'Oi');
    await t.pump();
    s.troca = (p) => p.rota == '/enviar' ? throw const SocketException('caiu') : null;
    await _toca(t, find.text('Enviar'));
    expect(find.textContaining('ele não sai duas vezes'), findsOneWidget);
    s.troca = (p) => p.rota == '/enviar' ? ServidorEmail.json({'ok': false, 'erro': 'Não sei se saiu. Confira em Enviados.', 'error': 'Não sei se saiu. Confira em Enviados.', 'tipo': 'incerto'}, 502) : null;
    await _toca(t, find.text('Enviar'));
    expect(find.textContaining('Confira em Enviados'), findsOneWidget);
    expect(s.de('/enviar').map((p) => p.d['envio']).toSet().length, 1);
    final b = t.widget<FilledButton>(find.ancestor(of: find.text('Enviar'), matching: find.byWidgetPredicate((w) => w is FilledButton)).first);
    expect(b.onPressed, isNull);
    await _fecha(t);
  });

  testWidgets('anexo em partes, com uma parte que volta', (t) async {
    final s = ServidorEmail();
    await _abre(t, s);
    await _toca(t, find.text('Escrever'));
    final e = t.state<EscreverEmailState>(find.byType(EscreverEmail));
    final d = Directory.systemTemp.createTempSync('cc_anexo');
    final f = File('${d.path}/planilha.csv')..writeAsBytesSync(List.filled(100000, 65));
    final vazio = File('${d.path}/vazio.txt')..writeAsBytesSync(const []);
    var vez = 0;
    s.troca = (p) => p.rota == '/anexo/parte' && ++vez == 2 ? ServidorEmail.json({'ok': false, 'erro': 'fora de ordem', 'recebido': 65536}, 409) : null;
    e.anexar([vazio, f]);
    await t.pump();
    expect(find.textContaining('vazio.txt está vazio'), findsOneWidget);
    expect(find.text('planilha.csv'), findsOneWidget);
    for (var i = 0; i < 40 && e.enviandoAnexo; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(s.de('/anexo/parte').length, 3);
    expect(s.de('/anexo/iniciar').single.d, containsPair('tamanho', '100000'));
    expect(find.text('planilha.csv'), findsOneWidget);
    expect(e.temAlgo, isTrue);
    await t.runAsync(e.guardar);
    await t.pump();
    expect(s.de('/rascunho').single.d['anexos'], '["${'a' * 32}"]');
    expect(find.text('Salvo às 10:42'), findsOneWidget);
    await t.runAsync(e.guardar);
    expect(s.de('/rascunho').length, 1, reason: 'sem mudança não salva de novo');
    await _fecha(t);
    d.deleteSync(recursive: true);
  });

  testWidgets('sair com e-mail não salvo e o servidor fora: a cópia fica neste computador', (t) async {
    final s = ServidorEmail();
    final c = await _abre(t, s);
    await _toca(t, find.text('Escrever'));
    await t.enterText(_campo(0), 'rui@exemplo.com,');
    await t.pump();
    s.troca = (p) => p.rota == '/rascunho' ? ServidorEmail.json({'ok': false, 'erro': 'fora do ar'}, 503) : null;
    expect(c.emailAberto!(), isTrue);
    Object? erro;
    await t.runAsync(() => c.guardarEmail!().catchError((Object e) => erro = e));
    expect(erro, isNotNull);
    await t.pump();
    expect((c.arm.prefs[prefRecuperar] as Map)['para'], 'rui@exemplo.com');
    // Fechando a tela o aviso aparece na próxima abertura, e o texto volta.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    s.troca = null;
    await t.pumpWidget(app(c, Brightness.light, Casca(c, Atualizador(c, c.arm, Notificacoes()), aoMinimizar: () async {})));
    await _espera(t);
    await _espera(t);
    await _toca(t, find.text('Abrir'));
    expect(find.text('rui@exemplo.com'), findsOneWidget);
    await _fecha(t);
  });

  testWidgets('mover, seleção, busca, filtro e pastas', (t) async {
    final s = ServidorEmail();
    final c = await _abre(t, s);
    await _toca(t, find.text('Mariana Vasconcelos'));
    await _toca(t, _dica('Excluir'));
    expect(s.de('/mover').single.d, containsPair('uids', '64'));
    expect(s.de('/mover').single.d, containsPair('para', '@lixeira'));
    // Abre a seguinte.
    expect(s.de('/mensagem').last.d['uid'], '63');
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Buscar')).last, 'nada');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await _espera(t);
    expect(s.de('/mensagens').last.d['q'], 'nada');
    await _toca(t, find.text('Spam'));
    expect(s.de('/mensagens').last.d['pasta'], 'Junk');
    expect(s.de('/mensagens').last.d.containsKey('q'), isFalse);
    // A outra caixa, pelo aviso.
    Casca.abrirEmail(3);
    await _espera(t);
    await _espera(t);
    expect(find.text('Cliente Dois'), findsOneWidget);
    expect(c.email.naTela, 3);
    Casca.irPara(0);
    await _espera(t);
    expect(c.email.naTela, 0);
    await _fecha(t);
  });

  testWidgets('sem caixa a aba não existe, e o erro ao abrir tem saída', (t) async {
    final s = ServidorEmail();
    s.troca = (p) => p.rota.isEmpty ? ServidorEmail.json({'ok': false, 'erro': 'O e-mail está fora do ar.'}, 503) : null;
    final c = await _abre(t, s);
    expect(find.text('O e-mail está fora do ar.'), findsOneWidget);
    s.troca = null;
    await _toca(t, find.textContaining('entar de novo'));
    await _espera(t);
    expect(find.text('Mariana Vasconcelos'), findsOneWidget);
    c.email.definirTem(false);
    await _espera(t);
    expect(find.text('Mariana Vasconcelos'), findsNothing);
    expect(find.text('E-mail'), findsNothing);
    await _fecha(t);
  });

  for (final escuro in [false, true]) {
    final suf = escuro ? '_escuro' : '';
    Future<void> foto(WidgetTester t, String n) => expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/email_$n$suf.png'));

    testWidgets('imagem: leitura$suf', (t) async {
      final s = ServidorEmail();
      await _abre(t, s, escuro: escuro);
      await _toca(t, find.text('Notas de dezembro e comprovante'));
      await t.runAsync(() async {
        for (final x in t.elementList(find.byType(Image))) {
          await precacheImage((x.widget as Image).image, x);
        }
      });
      await _espera(t);
      await foto(t, 'leitura');
      await _toca(t, find.text('Ofertas de fim de ano'));
      await foto(t, 'ofertas');
      await _fecha(t);
    });

    testWidgets('imagem: escrever$suf', (t) async {
      final s = ServidorEmail();
      await _abre(t, s, escuro: escuro);
      await _toca(t, find.text('Mariana Vasconcelos'));
      await _toca(t, _dica('Responder a todos'));
      final corpo = find.descendant(of: find.byType(EscreverEmail), matching: find.byWidgetPredicate((w) => w is TextField && w.maxLines == null));
      await t.enterText(corpo, 'Olá, Mariana!\n\nO repasse de novembro foi feito hoje.\n\n• Contrato 4471\n• Valor conferido');
      await _espera(t);
      await _toca(t, find.text('Ajuda da IA'));
      await t.enterText(find.byWidgetPredicate((w) => w is TextField && w.maxLength == 1500), 'confirmar o repasse');
      await _toca(t, find.text('Escrever para mim'));
      expect(s.de('/ia').single.d['uid'], '64');
      await foto(t, 'escrever');
      await _fecha(t);
    });

    testWidgets('imagem: janela estreita$suf', (t) async {
      final s = ServidorEmail();
      await _abre(t, s, larg: 1000, escuro: escuro);
      await _toca(t, find.text('Mariana Vasconcelos'));
      await foto(t, 'estreita');
      await _toca(t, _dica('Ajustes do e-mail'));
      await foto(t, 'ajustes');
      await _fecha(t);
    });
  }
}
