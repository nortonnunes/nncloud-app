// O e-mail: as regras que não dependem de tela (texto do editor, endereços, preparo da
// mensagem recebida, aviso de e-mail novo, datas e tamanhos).
import 'package:conecta_callcenter/api/cliente.dart';
import 'package:conecta_callcenter/servicos/alertas.dart';
import 'package:conecta_callcenter/servicos/email.dart';
import 'package:conecta_callcenter/telas/conversas/formato.dart';
import 'package:conecta_callcenter/telas/email/corpo.dart';
import 'package:conecta_callcenter/telas/email/email_api.dart';
import 'package:conecta_callcenter/telas/email/texto.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = 'http://teste';

/// Ida e volta: HTML → editor → HTML.
String _volta(String h) {
  final l = lerTexto(h);
  final t = StringBuffer();
  final e = <Estilo>[];
  for (final p in l.partes) {
    t.write(p.texto);
    e.addAll(List.filled(p.texto.length, p.estilo));
  }
  return htmlDoTexto(t.toString(), e);
}

String _texto(String h) => lerTexto(h).partes.map((p) => p.texto).join();

({VigiaEmail v, List<AvisoMensagem> notif, Alertas al}) _vigia() {
  final notif = <AvisoMensagem>[];
  final al = Alertas()
    ..tocarSom = (() async {})
    ..mostrarNotificacao = ((a) async => notif.add(a));
  return (v: VigiaEmail(Api(base: _base), al)..tem = true, notif: notif, al: al);
}

Map _naoLidas(List<(int, int, String, String)> l, {bool aviso = true}) => {
      'ok': true,
      'aviso': aviso,
      'caixas': [
        for (final (id, n, marca, de) in l) {'id': id, 'nome': 'Caixa $id', 'novas': n, 'marca': marca, 'de': de}
      ]
    };

void main() {
  group('texto do editor', () {
    test('ida e volta não muda o que o editor sabe fazer', () {
      for (final h in [
        'Olá',
        'Olá<br>mundo',
        'Olá <b>mundo</b>',
        '<b><i><u>tudo</u></i></b> e nada',
        'Linha 1<br><br>Linha 3',
        'Antes<ul><li>um</li><li>dois <b>2</b></li></ul>depois',
        'a &lt; b &amp;&amp; c &gt; d',
        'Veja <a href="https://exemplo.com/a?b=1&amp;c=2">https://exemplo.com/a?b=1&amp;c=2</a>.',
      ]) {
        expect(lerTexto(h).simples, isTrue, reason: h);
        expect(_volta(h), h);
      }
    });

    test('parágrafos e listas numeradas viram linhas', () {
      expect(_texto('<p>Um</p><p>Dois</p>'), 'Um\n\nDois');
      expect(_texto('<div>Um</div><div>Dois</div>'), 'Um\nDois');
      expect(_texto('<ol><li>a</li><li>b</li></ol>'), '1. a\n2. b');
      expect(_texto('  muito \n  espaço  '), 'muito espaço');
      expect(_texto('fim<br><br><br>'), 'fim');
      expect(_texto('a<br><br><br><br><br><br>b'), 'a\n\n\nb');
      expect(_texto('emoji 👍 <b>e 👩‍👩‍👧</b>'), 'emoji 👍 e 👩‍👩‍👧');
    });

    test('o que o editor não sabe fazer é avisado, não convertido', () {
      for (final h in [
        '<table><tr><td>a</td></tr></table>',
        'foto <img src="/email/anexo?t=1">',
        '<span style="color:#ff0000">vermelho</span>',
        '<p style="text-align:center">meio</p>',
        '<blockquote>citação</blockquote>',
        '<a href="https://exemplo.com">clique aqui</a>',
        '<h2>Título</h2>',
      ]) {
        expect(lerTexto(h).simples, isFalse, reason: h);
      }
      expect(lerTexto('<a href="mailto:a@b.com">a@b.com</a>').simples, isTrue);
      expect(lerTexto('<a href="https://b.com/">b.com</a>').simples, isTrue);
    });

    test('nada digitado vira marcação', () {
      const t = '<script>alert(1)</script> "aspas" www.exemplo.com, e fim';
      expect(htmlDoTexto(t, List.filled(t.length, Estilo.nada)),
          '&lt;script&gt;alert(1)&lt;/script&gt; &quot;aspas&quot; <a href="https://www.exemplo.com">www.exemplo.com</a>, e fim');
    });
  });

  group('endereços', () {
    test('separar', () {
      expect(separarEnderecos('a@b.com, c@d.com; e@f.com\ng@h.com'), ['a@b.com', 'c@d.com', 'e@f.com', 'g@h.com']);
      expect(separarEnderecos('"Silva, Ana" <ana@b.com>, x@y.com'), ['"Silva, Ana" <ana@b.com>', 'x@y.com']);
      expect(separarEnderecos(' , ;'), isEmpty);
    });
    test('validar e nome', () {
      for (final b in ['ana@b.com', 'Ana <ana@b.com.br>', '"Silva, A" <a.b+c@x-y.org>']) {
        expect(enderecoValido(b), isTrue, reason: b);
      }
      for (final r in ['ana', 'ana@', 'ana@b', '@b.com', 'ana b@c.com', 'a@b..com', 'Ana <>']) {
        expect(enderecoValido(r), isFalse, reason: r);
      }
      expect(nomeDoEndereco('"Silva, Ana" <ana@b.com>'), 'Silva, Ana');
      expect(nomeDoEndereco('ana@b.com'), 'ana@b.com');
      expect(const PessoaEmail('Silva, Ana', 'ana@b.com').campo, '"Silva, Ana" <ana@b.com>');
      expect(const PessoaEmail('', 'ana@b.com').campo, 'ana@b.com');
    });
    test('falar de anexo', () {
      expect(falaDeAnexo.hasMatch('Segue em anexo a nota.'), isTrue);
      expect(falaDeAnexo.hasMatch('Anexei o boleto'), isTrue);
      expect(falaDeAnexo.hasMatch('Tudo certo por aqui'), isFalse);
    });
    test('mailto', () {
      final m = CartaInicial.mailto('mailto:ana@b.com?subject=Ol%C3%A1%20l%C3%A1&body=Linha%201%0ALinha%20%3Cb%3E2&cc=c@d.com');
      expect((m.para, m.cc, m.assunto, m.html), ('ana@b.com', 'c@d.com', 'Olá lá', 'Linha 1<br>Linha &lt;b&gt;2'));
      expect(CartaInicial.mailto('mailto:%ZZ').para, isNotEmpty);
    });
  });

  group('mensagem recebida', () {
    test('ataques', () {
      final c = prepararCorpo(
          '<p onclick="x()">oi</p><script>alert(1)</script><style>p{display:none}</style><iframe src="https://mau.com"></iframe>'
          '<form action="https://mau.com"><input name="senha"></form><a href="javascript:alert(1)">clique</a>'
          '<img src="https://mau.com/pixel.gif"><img src="file:///etc/passwd"><img src="http://teste/v1/callapp/email/x"><svg><a href="https://mau.com">x</a></svg>',
          '.wm-msg{display:none;position:fixed;color:#112233}',
          _base);
      for (final r in ['script', 'onclick', 'iframe', '<form', '<input', 'javascript', 'mau.com', 'passwd', 'display:none', 'position', '<svg', '<style']) {
        expect(c.html, isNot(contains(r)), reason: r);
      }
      expect(c.html, contains('color:#112233'));
      expect(c.html, contains('>oi</p>'));
      expect(RegExp('<img').hasMatch(c.html), isFalse);
    });

    test('imagens: só as da nossa API', () {
      final c = prepararCorpo('<img src="/email/arquivo?caixa=1&amp;p=2"><img data-wm-bloqueada="1" alt="Banner"><img src="data:image/png;base64,AAAA"><img src="data:text/html;base64,AAAA">', '', _base);
      expect(c.html, contains('src="$_base/v1/callapp/email/arquivo?caixa=1&amp;p=2"'));
      expect(c.html, contains('data-wm-bloqueada'));
      expect(c.html, contains('data:image/png'));
      expect(c.html, isNot(contains('text/html')));
    });

    test('link que mostra um endereço e leva a outro', () {
      final c = prepararCorpo('<a href="http://golpe.net/entrar" data-wm-destino="golpe.net">https://banco.com</a>', '', _base);
      expect(c.suspeitos['http://golpe.net/entrar']!.destino, 'golpe.net');
      expect(c.suspeitos['http://golpe.net/entrar']!.texto, 'https://banco.com');
    });

    test('a folha de estilo vai para dentro de cada elemento, e o dele vence', () {
      final c = prepararCorpo('<p class="a" style="color:red">um</p><p class="a">dois</p>', '.wm-msg .a{color:blue !important;font-weight:bold} @media (max-width:600px){.a{display:none}} .wm-msg p:hover{color:green}', _base);
      expect(c.html, contains('style="color:blue ;font-weight:bold;color:red"'));
      expect(c.html, isNot(contains('display:none')));
      expect(c.html, isNot(contains('green')));
    });

    test('o histórico citado sai de vista, se há resposta antes', () {
      final c = prepararCorpo('<p>Pode sim.</p><div class="gmail_quote">Em 1/12, Ana escreveu: oi</div>', '', _base);
      expect(c.anterior, contains('Ana escreveu'));
      expect(c.html, isNot(contains('Ana escreveu')));
      final so = prepararCorpo('<div class="gmail_quote">Em 1/12, Ana escreveu: oi</div>', '', _base);
      expect(so.anterior, isNull);
      expect(so.html, contains('Ana escreveu'));
      expect(prepararCorpo(' <br> ', '', _base).vazio, isTrue);
    });

    test('html quebrado e enorme não derruba', () {
      expect(() => prepararCorpo('<div><p>aberto <b>sem <table><tr>fim', '.wm-msg{{{', _base), returnsNormally);
      final grande = List.generate(4000, (i) => '<p class="c${i % 30}">linha $i</p>').join();
      final css = List.generate(300, (i) => '.wm-msg .c$i{color:#${(i % 10) * 111111}}').join();
      final t = Stopwatch()..start();
      prepararCorpo(grande, css, _base);
      expect(t.elapsedMilliseconds, lessThan(6000));
    });
  });

  group('e-mail novo', () {
    test('a primeira leitura não avisa; a chegada avisa quem mandou, uma vez', () {
      final (:v, :notif, :al) = _vigia();
      al.janelaEmFoco = false;
      expect(v.receber(_naoLidas([(1, 3, '.10', 'Fulano')])), isEmpty);
      expect(v.total, 3);
      expect(v.receber(_naoLidas([(1, 3, '.10', 'Fulano')])), isEmpty);
      expect(v.receber(_naoLidas([(1, 4, '.11', 'Mariana')])), [1]);
      expect(v.total, 4);
      expect(notif.single.textoNotificacao, 'De Mariana.');
      expect(notif.single.tituloNotificacao, 'E-mail novo');
      expect(v.receber(_naoLidas([(1, 4, '.11', 'Mariana')])), isEmpty);
    });

    test('ler ou apagar em outro lugar muda o número sem avisar', () {
      final (:v, :notif, :al) = _vigia();
      al.janelaEmFoco = false;
      v.receber(_naoLidas([(1, 3, '.10', '')]));
      var vezes = 0;
      v.mudou.addListener(() => vezes++);
      expect(v.receber(_naoLidas([(1, 2, '.10', '')])), isEmpty);
      expect(v.receber(_naoLidas([(1, 2, '.12', '')])), isEmpty);
      expect((v.total, vezes, notif.length), (2, 2, 0));
    });

    test('aviso desligado e caixa na tela', () {
      final (:v, :notif, :al) = _vigia();
      al.janelaEmFoco = false;
      v.receber(_naoLidas([(1, 0, '.1', '')]));
      expect(v.receber(_naoLidas([(1, 1, '.2', 'X')], aviso: false)), isEmpty);
      al.janelaEmFoco = true;
      v.naTela = 1;
      expect(v.receber(_naoLidas([(1, 2, '.3', 'X')])), isEmpty);
      expect((v.total, notif.length, al.quadros.value.length), (2, 0, 0));
    });

    test('duas caixas: o aviso diz qual, e junta a mesma', () {
      final (:v, :notif, :al) = _vigia();
      al.janelaEmFoco = true;
      v.receber(_naoLidas([(1, 0, '.1', ''), (3, 0, '.1', '')]));
      expect(v.receber(_naoLidas([(1, 1, '.2', 'Ana'), (3, 2, '.3', 'Rui')])), [1, 3]);
      expect(al.quadros.value.map((q) => q.previa), containsAll(['De Ana em Caixa 1.', 'De Rui em Caixa 3.']));
      v.receber(_naoLidas([(1, 1, '.2', 'Ana'), (3, 3, '.4', 'Bia')]));
      expect(al.quadros.value.length, 2);
      expect(al.quadros.value.firstWhere((q) => q.email == 3).quantas, 3);
      al.fecharEmail(3);
      expect(al.quadros.value.single.email, 1);
      expect(notif, isEmpty);
    });

    test('o número da tela vale mais que uma consulta a caminho', () {
      final (:v, notif: _, al: _) = _vigia();
      final h = DateTime(2026, 12, 30, 10);
      v.receber(_naoLidas([(1, 5, '.1', '')]), agora: h);
      v.daTela(1, 4, agora: h);
      expect(v.total, 4);
      v.receber(_naoLidas([(1, 5, '.1', '')]), agora: h.add(const Duration(seconds: 3)));
      expect(v.total, 4);
      v.receber(_naoLidas([(1, 5, '.1', '')]), agora: h.add(const Duration(seconds: 40)));
      expect(v.total, 5);
    });

    test('perder a caixa ou sair da conta zera tudo', () {
      final (:v, notif: _, al: _) = _vigia();
      v.receber(_naoLidas([(1, 5, '.1', '')]));
      v.definirTem(false);
      expect((v.tem, v.total), (false, 0));
      v.definirTem(true);
      expect(v.receber(_naoLidas([(1, 9, '.9', 'X')])), isEmpty);
      v.limpar();
      expect((v.tem, v.total), (false, 0));
    });
  });

  test('datas e tamanhos', () {
    final h = DateTime(2026, 12, 30, 15);
    int em(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    expect(quandoEmail(em(DateTime(2026, 12, 30, 9, 5)), agora: h), '09:05');
    expect(quandoEmail(em(DateTime(2026, 12, 29, 23, 59)), agora: h), 'ontem');
    expect(quandoEmail(em(DateTime(2026, 12, 26, 1)), agora: h), 'sáb');
    expect(quandoEmail(em(DateTime(2026, 12, 23, 23)), agora: h), '23/12');
    expect(quandoEmail(em(DateTime(2025, 1, 2, 3)), agora: h), '02/01/25');
    expect(quandoEmail(0), '');
    expect(quandoEmail(em(DateTime(2026, 12, 30, 9, 5)), agora: h, inteiro: true), 'hoje, 09:05');
    expect(quandoEmail(em(DateTime(2025, 12, 1, 9, 5)), agora: h, inteiro: true), 'seg, 01/12/2025, 09:05');
    expect([0, 999, 1024, 1536, 18874368, 5368709120].map(tamanhoEmail), ['0 B', '999 B', '1 KB', '1,5 KB', '18 MB', '5 GB']);
    expect(novoEnvio(), matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(EmailApi.caminho('/email/arquivo?x=1'), '/v1/callapp/email/arquivo?x=1');
  });
}
