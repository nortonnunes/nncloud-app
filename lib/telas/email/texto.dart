// O texto que se escreve num e-mail: o editor guarda letras e estilos (negrito, itálico,
// sublinhado); o servidor quer HTML, e devolve HTML (rascunho, proposta da IA).
//
// ⚠️ O editor do app faz MENOS que o do site: não tem tabela, imagem no texto nem link com
// outro nome. Um rascunho feito lá com uma dessas coisas NÃO é convertido (sumiria):
// `simples` volta falso, e a tela o mantém inteiro, só para ler, embaixo do que se escreve.
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as leitor;

import '../conversas/formato.dart';

class TextoLido {
  final List<Parte> partes;
  final bool simples;
  const TextoLido(this.partes, this.simples);
  bool get vazio => partes.every((p) => p.texto.trim().isEmpty);
}

const _perde = {'img', 'table', 'hr', 'blockquote', 's', 'strike', 'del', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'sub', 'sup', 'pre', 'code'};
const _linha = {'div', 'li', 'tr', 'section', 'article', 'address', 'center', 'dd', 'dt'};

/// HTML do e-mail → trechos do editor.
TextoLido lerTexto(String html) {
  final texto = StringBuffer();
  final estilos = <Estilo>[];
  var simples = true;

  void poe(String t, Estilo e) {
    texto.write(t);
    estilos.addAll(List<Estilo>.filled(t.length, e));
  }

  int finais() {
    final t = texto.toString();
    var n = 0;
    while (n < t.length && t[t.length - 1 - n] == '\n') {
      n++;
    }
    return n;
  }

  void quebra(int n) {
    if (texto.isEmpty) return;
    for (var f = finais(); f < n; f++) {
      poe('\n', Estilo.nada);
    }
  }

  void anda(dom.Node no, Estilo e, String? marca, bool puro) {
    if (no is dom.Text) {
      var t = no.data.replaceAll('\u{200B}', '');
      if (!puro) {
        t = t.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ');
        final antes = texto.toString();
        if (antes.isEmpty || antes.endsWith('\n') || antes.endsWith(' ')) t = t.replaceFirst(RegExp(r'^ +'), '');
      }
      t = t.replaceAll('\u{00A0}', ' ');
      if (t.isNotEmpty) poe(t, e);
      return;
    }
    if (no is! dom.Element) return;
    final tag = no.localName ?? '';
    if (tag == 'br') {
      poe('\n', Estilo.nada);
      return;
    }
    if (_perde.contains(tag)) simples = false;
    final st = (no.attributes['style'] ?? '').toLowerCase();
    if (RegExp(r'(^|;)\s*(color|background|background-color|font-size|text-align)\s*:').hasMatch(st)) simples = false;
    if (tag == 'font' && no.attributes.isNotEmpty) simples = false;
    if (tag == 'a') {
      final h = (no.attributes['href'] ?? '').trim(), t = no.text.trim();
      String so(String s) => s.toLowerCase().replaceFirst(RegExp(r'^(mailto:|https?://)'), '').replaceFirst(RegExp(r'/$'), '');
      if (h.isNotEmpty && so(h) != so(t)) simples = false;
    }
    if (tag == 'img') return;
    var ne = e;
    if (tag == 'b' || tag == 'strong' || RegExp(r'^h\d$').hasMatch(tag)) ne = ne.com(b: true);
    if (tag == 'i' || tag == 'em') ne = ne.com(i: true);
    if (tag == 'u') ne = ne.com(u: true);
    final paragrafo = tag == 'p' || RegExp(r'^h\d$').hasMatch(tag);
    if (paragrafo) quebra(2);
    if (_linha.contains(tag) || tag == 'ul' || tag == 'ol' || tag == 'table' || tag == 'blockquote' || tag == 'pre') quebra(1);
    if (tag == 'ul' || tag == 'ol') {
      var n = int.tryParse(no.attributes['start'] ?? '') ?? 1;
      for (final f in no.nodes) {
        if (f is dom.Element && f.localName == 'li') {
          quebra(1);
          poe(tag == 'ol' ? '${n++}. ' : '• ', Estilo.nada);
          for (final g in f.nodes) {
            anda(g, ne, null, puro);
          }
        } else if (f is dom.Element) {
          anda(f, ne, null, puro);
        }
      }
      quebra(1);
      return;
    }
    final pu = puro || tag == 'pre';
    for (final f in no.nodes) {
      anda(f, ne, null, pu);
    }
    if (paragrafo) quebra(2);
    if (_linha.contains(tag) || tag == 'table' || tag == 'blockquote' || tag == 'pre') quebra(1);
    if ((tag == 'td' || tag == 'th') && no.nextElementSibling != null) poe(' ', Estilo.nada);
  }

  for (final n in leitor.parseFragment(html).nodes) {
    anda(n, Estilo.nada, null, false);
  }

  // Sem as linhas em branco do fim, e no máximo duas seguidas no meio.
  final cru = texto.toString();
  final t = StringBuffer();
  final es = <Estilo>[];
  final fim = cru.trimRight().length;
  var seguidas = 0;
  for (var k = 0; k < fim; k++) {
    seguidas = cru[k] == '\n' ? seguidas + 1 : 0;
    if (seguidas > 3) continue;
    t.write(cru[k]);
    es.add(estilos[k]);
  }
  final partes = <Parte>[];
  final s = t.toString();
  var k = 0;
  while (k < s.length) {
    var j = k;
    while (j < s.length && es[j] == es[k]) {
      j++;
    }
    partes.add(Parte(s.substring(k, j), es[k]));
    k = j;
  }
  return TextoLido(partes, simples);
}

String _escapa(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

final _reLink = RegExp(r'(https?://|www\.)[^\s<>"]+', caseSensitive: false);

/// Um trecho de estilo único, com os endereços virando links.
String _comLinks(String t) {
  final b = StringBuffer();
  var i = 0;
  for (final m in _reLink.allMatches(t)) {
    var u = m.group(0)!;
    while (u.isNotEmpty && '.,;:!?)]}'.contains(u[u.length - 1])) {
      u = u.substring(0, u.length - 1);
    }
    if (u.length < 5) continue;
    b.write(_escapa(t.substring(i, m.start)));
    b.write('<a href="${_escapa(u.toLowerCase().startsWith('www.') ? 'https://$u' : u)}">${_escapa(u)}</a>');
    i = m.start + u.length;
  }
  b.write(_escapa(t.substring(i)));
  return b.toString();
}

/// O que está no editor → HTML. Linhas que começam com "• " viram lista.
String htmlDoTexto(String texto, List<Estilo> estilos) {
  String trecho(int ini, int fim) {
    final b = StringBuffer();
    var k = ini;
    while (k < fim) {
      final e = k < estilos.length ? estilos[k] : Estilo.nada;
      var j = k;
      while (j < fim && (j < estilos.length ? estilos[j] : Estilo.nada) == e) {
        j++;
      }
      var h = _comLinks(texto.substring(k, j));
      if (e.u) h = '<u>$h</u>';
      if (e.i) h = '<i>$h</i>';
      if (e.b) h = '<b>$h</b>';
      b.write(h);
      k = j;
    }
    return b.toString();
  }

  final b = StringBuffer();
  var ini = 0;
  var lista = false, primeira = true;
  while (ini <= texto.length) {
    var fim = texto.indexOf('\n', ini);
    if (fim < 0) fim = texto.length;
    final item = texto.startsWith('• ', ini) && fim - ini >= 2;
    if (item) {
      if (!lista) b.write('<ul>');
      b.write('<li>${trecho(ini + 2, fim)}</li>');
      lista = true;
    } else {
      if (lista) {
        b.write('</ul>');
        lista = false;
      } else if (!primeira) {
        b.write('<br>');
      }
      b.write(trecho(ini, fim));
    }
    primeira = false;
    ini = fim + 1;
  }
  if (lista) b.write('</ul>');
  return b.toString();
}

/// "segue em anexo", "anexei"… sem nenhum anexo: a tela pergunta antes de enviar.
final falaDeAnexo = RegExp(r'\b(em anexo|segue(m)? (o )?anexo|anexei|anexad[oa]s?)\b', caseSensitive: false);

/// Os endereços de um campo (vírgula, ponto e vírgula ou linha; nome entre aspas fica inteiro).
List<String> separarEnderecos(String s) {
  final out = <String>[];
  final b = StringBuffer();
  var aspas = false;
  for (final c in s.split('')) {
    if (c == '"') aspas = !aspas;
    if (!aspas && (c == ',' || c == ';' || c == '\n')) {
      out.add(b.toString());
      b.clear();
      continue;
    }
    b.write(c);
  }
  out.add(b.toString());
  return [for (final x in out) if (x.trim().isNotEmpty) x.trim()];
}

final _reEmail = RegExp(r'^[^\s@<>",;]+@[^\s@<>",;.]+(\.[^\s@<>",;.]+)+$');

/// O endereço dentro de `Nome <email>`.
String soEndereco(String s) {
  final m = RegExp(r'<([^<>]*)>\s*$').firstMatch(s);
  return (m?.group(1) ?? s).trim();
}

bool enderecoValido(String s) => _reEmail.hasMatch(soEndereco(s));

/// Como o endereço aparece na etiqueta: o nome, ou o próprio endereço.
String nomeDoEndereco(String s) {
  final m = RegExp(r'^(.*)<[^<>]*>\s*$').firstMatch(s);
  final n = (m?.group(1) ?? '').trim().replaceAll('"', '');
  return n.isEmpty ? soEndereco(s) : n;
}
