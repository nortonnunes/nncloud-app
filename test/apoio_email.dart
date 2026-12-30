// O servidor de mentira do e-mail: responde com as respostas REAIS da API (gravadas em
// test/fixtures/email.json, com nomes de exemplo) e guarda cada pedido, para o teste
// conferir o que o app mandou.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:conecta_callcenter/api/cliente.dart';
import 'package:conecta_callcenter/servicos/armazenamento.dart';
import 'package:conecta_callcenter/servicos/controle.dart';
import 'package:conecta_callcenter/telas/email/corpo.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'telas_test.dart' show apiFalsa;

class PedidoEmail {
  final String metodo, rota;
  final Map<String, String> d;
  const PedidoEmail(this.metodo, this.rota, this.d);
  @override
  String toString() => '$metodo $rota $d';
}

class ServidorEmail {
  final Map<String, dynamic> fx = jsonDecode(File('test/fixtures/email.json').readAsStringSync()) as Map<String, dynamic>;
  final pedidos = <PedidoEmail>[];

  /// Resposta no lugar da padrão (nula = a padrão).
  http.Response? Function(PedidoEmail p)? troca;
  int enviados = 0;
  final _outra = apiFalsa();

  ServidorEmail() {
    // As datas da gravação envelhecem: as três primeiras viram de hoje e de ontem, e o
    // resto fica em 2025 (senão as imagens mudariam a cada dia).
    final h = DateTime.now();
    int em(int dias, int hora, int min) => DateTime(h.year, h.month, h.day - dias, hora, min).millisecondsSinceEpoch ~/ 1000;
    final fixas = {64: em(0, 0, 1), 63: em(1, 16, 5), 62: em(1, 9, 30)};
    int data(int uid) => fixas[uid] ?? DateTime(2025, 11, 30, 8, 15).millisecondsSinceEpoch ~/ 1000 - (61 - uid) * 86400;
    for (final i in (fx['lista'] as Map)['itens'] as List) {
      i['quando'] = data(i['uid'] as int);
    }
    for (final k in fx.keys.where((k) => k.startsWith('m_'))) {
      final m = (fx[k] as Map)['m'] as Map;
      m['quando'] = data(m['uid'] as int);
    }
    for (final i in (fx['lista3'] as Map)['itens'] as List) {
      i['quando'] = em(1, 10, 0);
    }
  }

  List<PedidoEmail> de(String rota) => [for (final p in pedidos) if (p.rota == rota) p];
  static http.Response json(Object? v, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(v)), status, headers: {'content-type': 'application/json; charset=utf-8'});

  http.Response _responde(PedidoEmail p) {
    final cx = int.tryParse(p.d['caixa'] ?? '') ?? 0;
    switch (p.rota) {
      case '':
        return json({...fx['abre'] as Map, if (cx > 0) 'caixa': cx});
      case '/pastas':
        return json(fx['pastas']);
      case '/mensagens':
        if (cx == 3) return json(fx['lista3']);
        if (p.d['pasta'] != 'INBOX') return json({'ok': true, 'pasta': p.d['pasta'], 'papel': 'spam', 'itens': [], 'total': 0, 'pagina': 1, 'paginas': 1});
        if (p.d['q'] == 'nada') return json({...fx['lista'] as Map, 'itens': [], 'total': 0, 'paginas': 1});
        return json(fx['lista']);
      case '/mensagem':
        final u = p.d['uid'];
        if (u == '63') return json(fx[p.d['imagens'] == '1' ? 'm_ofertas_img' : 'm_ofertas']);
        return json(fx[u == '62' ? 'm_anexos' : u == '61' ? 'm_ataque' : 'm_duvida']);
      case '/escrever':
        return json(fx['e_${p.d['modo'] == 'todos' ? 'todos' : p.d['modo']}'] ??
            {
              'ok': true,
              'carta': {'envio': 'ab' * 16, 'modo': 'novo', 'para': 'ana@empresa.com.br', 'cc': '', 'cco': '', 'assunto': 'Rascunho', 'html': 'Texto <b>forte</b>', 'pasta': '', 'uid': 0, 'assinatura': true, 'incluir': false, 'anexos': []}
            });
      case '/enderecos':
        return json({
          'ok': true,
          'itens': [
            {'nome': 'Bruna Alves', 'email': 'bruna@empresa.com.br'},
            {'nome': 'Bruno Lima', 'email': 'bruno@empresa.com.br'},
          ]
        });
      case '/rascunho':
        return json({'ok': true, 'quando': '10:42'});
      case '/enviar':
        enviados++;
        return json({'ok': true, 'aviso': ''});
      case '/mover':
        return json({'ok': true, 'n': '${p.d['uids']}'.split(',').length, 'para': 'Lixeira', 'feito': 'movidas'});
      case '/anexo/iniciar':
        return json({'ok': true, 'id': 'f' * 32, 'parte': 65536});
      case '/anexo/concluir':
        return json({
          'ok': true,
          'anexo': {'token': 'a' * 32, 'nome': 'planilha.csv', 'tamanho': 100000}
        });
      case '/ajustes':
        return json({
          'ok': true,
          'ausencia': {'ativa': true, 'inicio': '2026-12-23', 'fim': '2027-01-04', 'assunto': 'Estou de férias', 'texto': 'Volto em 5 de janeiro.', 'por': ''},
          'remetentes': ['ofertas@loja-exemplo.com'],
          'aviso': true
        });
      case '/ia':
        return json(p.d['acao'] == 'resumir'
            ? {'ok': true, 'texto': 'A operadora pede a confirmação do repasse de novembro até sexta.'}
            : {'ok': true, 'html': 'Olá, Mariana!<br><br>O repasse de novembro foi feito <b>hoje</b>.<br><br>Abraço,'});
      case '/nao-lidas':
        return json(fx['naolidas']);
    }
    return json({'ok': true});
  }

  http.Client cliente() => MockClient((r) async {
        const base = '/v1/callapp/email';
        if (!r.url.path.startsWith(base)) {
          final copia = http.Request(r.method, r.url)
            ..headers.addAll(r.headers)
            ..bodyBytes = r.bodyBytes;
          return http.Response.fromStream(await _outra.send(copia));
        }
        final d = {...r.url.queryParameters};
        if ((r.headers['content-type'] ?? '').startsWith('application/x-www-form-urlencoded')) d.addAll(r.bodyFields);
        final p = PedidoEmail(r.method, r.url.path.substring(base.length), d);
        pedidos.add(p);
        if (r.headers['authorization'] != 'Bearer nncall_y' || r.headers['x-nn-computador'] != 'nncd_x') return json({'error': {'status': 401, 'message': 'sem chave'}}, 401);
        if (p.rota == '/anexo/parte') {
          final n = RegExp(r'name="inicio"\r\n\r\n(\d+)').firstMatch(latin1.decode(r.bodyBytes))!.group(1)!;
          return troca?.call(PedidoEmail(p.metodo, p.rota, {'inicio': n})) ?? json({'ok': true, 'recebido': int.parse(n) + 65536 > 100000 ? 100000 : int.parse(n) + 65536});
        }
        return troca?.call(p) ?? _responde(p);
      });
}

/// A imagem que o e-mail pediria da API: aqui, uma do próprio app.
final imagensPedidas = <String>[];
void imagensLocais() {
  final png = Uint8List.fromList(File('assets/icone.png').readAsBytesSync());
  imagensPedidas.clear();
  CorpoEmail.imagem = (u, c) {
    imagensPedidas.add(u);
    return MemoryImage(png);
  };
}

Future<Controle> controleEmail(ServidorEmail s, {bool escuro = false}) async {
  final arm = Armazenamento()..usarTokenFixo = true;
  await arm.iniciar(base: Directory.systemTemp.createTempSync('cc_mail'));
  final c = Controle(arm, api: Api(base: 'http://teste', chave: 'nncd_x', token: 'nncall_y', cliente: s.cliente()))
    ..fase = Fase.pronto
    ..eu = {
      'id': 1,
      'nome': 'Ana Lima',
      'primeiro': 'Ana',
      'email': 'ana@empresa.com.br',
      'avatar': null,
      'status': {'codigo': 'disponivel', 'escolhido': 'disponivel', 'mensagem': ''},
      'computador': {'nome': 'CALL-PC-07', 'so': 'windows'},
    }
    ..aparencia = {
      'sistema': 'NN Conecta',
      'empresa': 'Empresa Exemplo',
      'site_url': 'https://exemplo.com',
      'rodape': {'texto': 'NN Conecta · Empresa Exemplo', 'denuncia': 'https://exemplo.com/denuncia', 'lgpd': 'https://exemplo.com/lgpd'},
    };
  if (escuro) c.modo = 'escuro';
  c.email.definirTem(true);
  await c.email.conferir();
  return c;
}
