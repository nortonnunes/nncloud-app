// Os menus e a pesquisa que o administrador desliga em Sistema → NN Unifi → Menus e
// pesquisa: o servidor manda `menus` no /eu e a tela obedece, sem precisar entrar de novo.
//   flutter test test/menus_test.dart --update-goldens   → gera os PNG
import 'dart:convert';
import 'dart:io';

import 'package:conecta_callcenter/api/cliente.dart';
import 'package:conecta_callcenter/servicos/armazenamento.dart';
import 'package:conecta_callcenter/servicos/atualizacao.dart';
import 'package:conecta_callcenter/servicos/controle.dart';
import 'package:conecta_callcenter/servicos/notificacoes.dart';
import 'package:conecta_callcenter/telas/atendimento/atendimento.dart';
import 'package:conecta_callcenter/telas/atendimento/busca_topo.dart';
import 'package:conecta_callcenter/telas/avisos.dart';
import 'package:conecta_callcenter/telas/casca.dart';
import 'package:conecta_callcenter/telas/conversas/conversas.dart';
import 'package:conecta_callcenter/telas/inicio.dart';
import 'package:conecta_callcenter/telas/news.dart';
import 'package:conecta_callcenter/widgets/topo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'telas_test.dart' show apiFalsa, app, controleFalso, fontes;

const tudo = {'inicio': true, 'conversas': true, 'email': true, 'atendimento': true, 'busca': true, 'news': true, 'avisos': true};

/// O que o /eu responde no teste (nulo = servidor antigo, sem a lista).
Map<String, bool>? menus;
var temCaixa = false;
var naoLidas = 0;

Future<Controle> controle() async {
  final modelo = await controleFalso(Directory.systemTemp.createTempSync('cc_mn'));
  final outra = apiFalsa();
  final cliente = MockClient((r) async {
    if (r.url.path == '/v1/callapp/eu') {
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'data': {
              ...modelo.eu!,
              'modo': 'claro',
              'nao_lidas': naoLidas,
              'webmail': {'tem': temCaixa},
              if (menus != null) 'menus': menus,
            }
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }
    final copia = http.Request(r.method, r.url)
      ..headers.addAll(r.headers)
      ..bodyBytes = r.bodyBytes;
    return http.Response.fromStream(await outra.send(copia));
  });
  final arm = Armazenamento()..usarTokenFixo = true;
  await arm.iniciar(base: Directory.systemTemp.createTempSync('cc_mn'));
  final c = Controle(arm, api: Api(base: 'http://teste', chave: 'nncd_x', token: 'nncall_y', cliente: cliente))
    ..fase = Fase.pronto
    ..aparencia = modelo.aparencia;
  await c.atualizarEu();
  return c;
}

Future<void> esperar(WidgetTester t, [int ms = 300]) async {
  await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await t.pump(const Duration(milliseconds: 60));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
  await t.pump();
}

Future<Controle> abrir(WidgetTester t, Map<String, bool>? m, {int aba = 0, Size tamanho = const Size(1440, 1000)}) async {
  t.view.physicalSize = tamanho;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  menus = m;
  Casca.aba.value = aba;
  Atendimento.pedido.value = null;
  late Controle c;
  await t.runAsync(() async => c = await controle());
  await t.pumpWidget(app(c, Brightness.light, Casca(c, Atualizador(c, c.arm, Notificacoes()), aoMinimizar: () async {})));
  await esperar(t);
  return c;
}

Future<void> mudar(WidgetTester t, Controle c, Map<String, bool>? m) async {
  menus = m;
  await t.runAsync(c.atualizarEu);
  await t.pump();
  await esperar(t);
}

List<String> links(WidgetTester t) => [for (final l in t.widgetList<LinkMenu>(find.byType(LinkMenu))) l.rotulo];
String ativo(WidgetTester t) => t.widgetList<LinkMenu>(find.byType(LinkMenu)).where((l) => l.ativo).map((l) => l.rotulo).join('|');
Map<String, bool> sem(List<String> areas) => {...tudo, for (final a in areas) a: false};

void main() {
  setUpAll(() async {
    await fontes();
    await initializeDateFormatting('pt_BR');
  });
  setUp(() {
    temCaixa = false;
    naoLidas = 0;
  });
  Future<void> fim(WidgetTester t) => t.pumpWidget(const SizedBox());

  testWidgets('tudo ligado e servidor antigo: o menu de sempre', (t) async {
    final c = await abrir(t, null);
    expect(links(t), ['Início', 'Conversas', 'Atendimento', 'NN News', 'Avisos']);
    expect(find.byType(BuscaDevedor), findsOneWidget);
    expect(find.byTooltip('Conversas'), findsOneWidget);
    await mudar(t, c, tudo);
    expect(links(t), ['Início', 'Conversas', 'Atendimento', 'NN News', 'Avisos']);
    expect(find.byType(BuscaDevedor), findsOneWidget);
    await fim(t);
  });

  testWidgets('só o Atendimento liberado: um link, a busca e nenhuma outra tela montada', (t) async {
    await abrir(t, sem(['inicio', 'conversas', 'email', 'news', 'avisos']));
    expect(links(t), ['Atendimento']);
    expect(ativo(t), 'Atendimento');
    expect(find.byType(BuscaDevedor), findsOneWidget);
    expect(find.byTooltip('Conversas'), findsNothing);
    for (final tela in [TelaInicio, TelaConversas, TelaNews, TelaAvisos]) {
      expect(find.byType(tela, skipOffstage: false), findsNothing, reason: '$tela');
    }
    expect(find.byType(TelaAtendimento), findsOneWidget);
    await fim(t);
  });

  testWidgets('pesquisa desligada: some do alto e a tela de Atendimento tem a dela', (t) async {
    final c = await abrir(t, sem(['busca']), aba: 4);
    expect(find.byType(BuscaDevedor), findsNothing);
    expect(links(t), contains('Atendimento'));
    expect(find.textContaining('no alto da tela'), findsNothing);
    expect(find.textContaining('Busque por nome'), findsOneWidget);
    // Busca pela tela e, no resultado, o campo continua ali com o que foi buscado.
    await t.enterText(find.byType(TextField), 'maria');
    await t.tap(find.text('Buscar'));
    await t.pump();
    await esperar(t);
    expect(find.widgetWithText(TextField, 'maria'), findsOneWidget);
    expect(find.text('Buscar'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/menus_sem_pesquisa.png'));
    // Religada: volta para o alto e o campo da tela sai do resultado.
    await mudar(t, c, tudo);
    expect(find.byType(BuscaDevedor), findsOneWidget);
    expect(find.text('Buscar'), findsNothing);
    await fim(t);
  });

  testWidgets('Atendimento desligado leva a pesquisa junto', (t) async {
    await abrir(t, {...tudo, 'atendimento': false});
    expect(links(t), ['Início', 'Conversas', 'NN News', 'Avisos']);
    expect(find.byType(BuscaDevedor), findsNothing);
    await fim(t);
  });

  testWidgets('desligada com a pessoa dentro da área: vai para a primeira que sobrou; religada, volta', (t) async {
    final c = await abrir(t, tudo, aba: 1);
    expect(ativo(t), 'Conversas');
    await mudar(t, c, sem(['conversas']));
    expect(ativo(t), 'Início');
    expect(find.byType(TelaConversas, skipOffstage: false), findsNothing);
    expect(find.byType(TelaInicio), findsOneWidget);
    await mudar(t, c, sem(['inicio', 'conversas']));
    expect(ativo(t), 'Atendimento');
    await mudar(t, c, tudo);
    expect(ativo(t), 'Conversas');
    expect(t.takeException(), isNull);
    await fim(t);
  });

  testWidgets('nada liberado: diz o que fazer', (t) async {
    await abrir(t, {for (final k in tudo.keys) k: false});
    expect(links(t), isEmpty);
    expect(find.textContaining('Nenhuma área está liberada'), findsOneWidget);
    expect(t.takeException(), isNull);
    await fim(t);
  });

  testWidgets('Início sem o NN News e sem os Avisos', (t) async {
    final c = await abrir(t, sem(['news', 'avisos']));
    expect(links(t), ['Início', 'Conversas', 'Atendimento']);
    expect(find.text('Os aniversariantes do mês.'), findsOneWidget);
    expect(find.textContaining('menu Avisos'), findsNothing);
    await mudar(t, c, tudo);
    expect(find.textContaining('Os avisos ficam no menu Avisos.'), findsOneWidget);
    await fim(t);
  });

  testWidgets('menu da conta: os avisos de mensagem só com Conversas ou E-mail', (t) async {
    final c = await abrir(t, sem(['conversas', 'email']));
    await t.tap(find.text('Ana').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Avisos de mensagem nova'), findsNothing);
    await t.tapAt(const Offset(20, 900));
    await t.pump(const Duration(milliseconds: 400));
    await mudar(t, c, tudo);
    await t.tap(find.text('Ana').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Avisos de mensagem nova'), findsOneWidget);
    await fim(t);
  });

  testWidgets('janela estreita com poucos menus não estoura', (t) async {
    for (final m in [tudo, sem(['busca']), sem(['inicio', 'conversas', 'news'])]) {
      await abrir(t, m, tamanho: const Size(960, 640));
      expect(t.takeException(), isNull);
      await fim(t);
    }
  });
}
