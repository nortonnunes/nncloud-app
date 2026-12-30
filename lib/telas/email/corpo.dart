// O corpo de um e-mail recebido.
//
// ⚠️⚠️ É conteúdo de FORA, escrito por qualquer um. O servidor já o entrega limpo (só
// etiquetas e estilos permitidos, imagem da internet bloqueada). Aqui há mais três
// defesas: o que não é texto e tabela é retirado de novo; imagem só carrega da NOSSA
// API, com o token (nenhum outro endereço é buscado); e nada disto é um navegador, então
// não existe script para rodar.
//
// O fundo é sempre branco, também no modo escuro: a maioria dos e-mails traz as próprias
// cores, pensadas para papel branco.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as leitor;

import '../../api/cliente.dart';
import '../../widgets/comum.dart';
import 'email_api.dart';

/// Um link cujo texto mostra um endereço e leva a outro.
class LinkSuspeito {
  final String texto, destino;
  const LinkSuspeito(this.texto, this.destino);
}

class CorpoPronto {
  final String html;

  /// O histórico citado (o que vem embaixo da resposta), atrás de um botão.
  final String? anterior;
  final Map<String, LinkSuspeito> suspeitos;
  final bool vazio;
  const CorpoPronto(this.html, this.anterior, this.suspeitos, this.vazio);
}

const _fora = 'script,style,link,meta,iframe,object,embed,base,form,input,button,textarea,select,video,audio,svg,title';
const _citacoes = '.gmail_quote, blockquote[type="cite"], .yahoo_quoted, .protonmail_quote';
const _blocosAlinhados = {'td', 'th', 'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'tr'};

typedef _Entrada = (String html, String css, String base);

/// Prepara o HTML para desenhar (função pura; mensagem grande vai para outro processo).
CorpoPronto prepararCorpo(String html, String css, String base) => _preparar((html, css, base));

CorpoPronto _preparar(_Entrada e) {
  final (html, css, base) = e;
  final raiz = dom.Element.tag('div')..classes.add('wm-msg');
  raiz.nodes.addAll(leitor.parseFragment(html).nodes.toList());
  for (final x in raiz.querySelectorAll(_fora)) {
    x.remove();
  }
  _aplicarFolha(raiz, css);

  final suspeitos = <String, LinkSuspeito>{};
  for (final x in raiz.querySelectorAll('*')) {
    final tag = x.localName ?? '';
    for (final k in x.attributes.keys.toList()) {
      final n = '$k'.toLowerCase();
      if (n.startsWith('on')) x.attributes.remove(k);
    }
    if (tag == 'a') {
      final h = (x.attributes['href'] ?? '').trim();
      if (!RegExp(r'^(https?:|mailto:)', caseSensitive: false).hasMatch(h)) {
        x.attributes.remove('href');
      } else {
        final d = x.attributes['data-wm-destino'];
        if (d != null && d.isNotEmpty) suspeitos[h] = LinkSuspeito(_corta(x.text.trim(), 120), d);
      }
    } else if (tag == 'img') {
      final s = (x.attributes['src'] ?? '').trim();
      if (s.startsWith('/email/')) {
        x.attributes['src'] = '$base${EmailApi.caminho(s)}';
      } else if (!RegExp(r'^data:image/(png|jpe?g|gif|webp);base64,', caseSensitive: false).hasMatch(s)) {
        x.attributes.remove('src');
        if (!x.attributes.containsKey('data-wm-bloqueada')) x.remove();
      }
    }
    _atributosAntigos(tag, x);
  }

  // O histórico citado sai de vista, se há texto antes dele.
  String? anterior;
  final q = raiz.querySelector(_citacoes);
  if (q != null && _textoAntes(raiz, q).trim().length >= 2) {
    anterior = q.outerHtml;
    q.remove();
  }
  final vazio = raiz.text.trim().isEmpty && raiz.querySelector('img') == null && anterior == null;
  return CorpoPronto(raiz.outerHtml, anterior, suspeitos, vazio);
}

String _corta(String s, int n) => s.length > n ? '${s.substring(0, n)}…' : s;

/// O texto que vem antes de `alvo` na ordem do documento.
String _textoAntes(dom.Element raiz, dom.Element alvo) {
  final b = StringBuffer();
  bool anda(dom.Node n) {
    for (final f in n.nodes) {
      if (identical(f, alvo)) return true;
      if (f is dom.Text) b.write(f.data);
      if (anda(f)) return true;
    }
    return false;
  }

  anda(raiz);
  return b.toString();
}

/// `estilo` antes do que o elemento já tem: o que está nele vence.
void _estiloAntes(dom.Element x, String estilo) {
  final a = (x.attributes['style'] ?? '').trim();
  x.attributes['style'] = a.isEmpty ? estilo : '$estilo;$a';
}

/// Atributos de e-mail antigo (`bgcolor`, `align`, `width`) que o desenhista só entende como estilo.
void _atributosAntigos(String tag, dom.Element x) {
  final e = <String>[];
  final bg = x.attributes['bgcolor'];
  if (bg != null && RegExp(r'^#?[0-9a-zA-Z]{3,20}$').hasMatch(bg.trim())) {
    final c = bg.trim();
    e.add('background-color:${RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(c) ? '#$c' : c}');
  }
  final al = (x.attributes['align'] ?? '').toLowerCase();
  if (_blocosAlinhados.contains(tag) && const {'left', 'right', 'center', 'justify'}.contains(al)) e.add('text-align:$al');
  if (tag == 'table' && al == 'center') e.add('margin:0 auto');
  if (tag == 'td' || tag == 'th' || tag == 'table') {
    final w = (x.attributes['width'] ?? '').trim();
    final m = RegExp(r'^(\d{1,4})(px|%)?$').firstMatch(w);
    if (m != null && m.group(1) != '0') e.add('width:${m.group(1)}${m.group(2) == '%' ? '%' : 'px'}');
  }
  if (tag == 'blockquote') e.add('margin:8px 0;padding-left:12px;border-left:2px solid #c9ced6;color:#444444');
  if (e.isNotEmpty) _estiloAntes(x, e.join(';'));
}

/// A folha de estilo do e-mail, passada para dentro de cada elemento (o desenhista só lê
/// o atributo `style`). Regra que ele não entende é pulada.
void _aplicarFolha(dom.Element raiz, String css) {
  var c = css.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  if (c.trim().isEmpty) return;
  // Blocos com @ (tela estreita, fontes) ficam de fora, com tudo o que têm dentro.
  final limpo = StringBuffer();
  var i = 0;
  while (i < c.length) {
    if (c[i] == '@') {
      var n = 0;
      while (i < c.length) {
        if (c[i] == '{') n++;
        if (c[i] == '}' && --n <= 0) break;
        if (c[i] == ';' && n == 0) break;
        i++;
      }
      i++;
      continue;
    }
    limpo.write(c[i]);
    i++;
  }
  c = limpo.toString();
  final juntos = <dom.Element, List<String>>{};
  var regras = 0;
  for (final m in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(c)) {
    if (++regras > 500) break;
    var decl = m.group(2)!.replaceAll(RegExp(r'!\s*important', caseSensitive: false), '').trim();
    decl = decl.replaceAll(RegExp(r';\s*$'), '');
    if (decl.isEmpty) continue;
    for (final parte in m.group(1)!.split(',')) {
      final sel = parte.trim();
      if (sel.isEmpty || sel.contains(':')) continue;
      if (sel == '.wm-msg') {
        // Era o `body`: valem a cor e a letra. Esconder ou dar altura à mensagem inteira, não.
        final so = decl.split(';').where((d) => RegExp(r'^\s*(color|background|background-color|font-family|font-size|line-height|text-align)\s*:', caseSensitive: false).hasMatch(d));
        if (so.isNotEmpty) (juntos[raiz] ??= []).add(so.join(';'));
        continue;
      }
      try {
        for (final x in raiz.querySelectorAll(sel.replaceFirst(RegExp(r'^\.wm-msg\s+'), ''))) {
          (juntos[x] ??= []).add(decl);
        }
      } catch (_) {
        // seletor que a biblioteca não conhece
      }
    }
  }
  juntos.forEach((x, d) => _estiloAntes(x, d.join(';')));
}

class _Fabrica extends WidgetFactory {
  final Api api;
  _Fabrica(this.api);

  /// ⚠️ Só a nossa API: qualquer outro endereço contaria a quem mandou que o e-mail foi aberto.
  @override
  ImageProvider? imageProviderFromNetwork(String url) =>
      url.startsWith('${api.base}$prefixoEmail/email/') ? CorpoEmail.imagem(url, api.cabecalhos()) : null;

  @override
  ImageProvider? imageProviderFromAsset(String url) => null;
  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;
}

class CorpoEmail extends StatefulWidget {
  final Api api;
  final String html, css;
  final void Function(String mailto) aoEscrever;

  /// Na conferência da mensagem original (embaixo da resposta) não há o que dobrar.
  final bool dobrar;
  const CorpoEmail(this.api, this.html, this.css, {super.key, required this.aoEscrever, this.dobrar = true});

  /// De onde vêm as imagens (os testes trocam por uma local).
  static ImageProvider Function(String url, Map<String, String> cabecalhos) imagem = (url, c) => NetworkImage(url, headers: c);

  @override
  State<CorpoEmail> createState() => _CorpoEmailState();
}

class _CorpoEmailState extends State<CorpoEmail> {
  static final _papel = ThemeData(brightness: Brightness.light, colorScheme: const ColorScheme.light(primary: Color(0xFF1A56C4)));
  CorpoPronto? _pronto;
  bool _anteriores = false;

  @override
  void initState() {
    super.initState();
    _preparar_();
  }

  @override
  void didUpdateWidget(covariant CorpoEmail old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html || old.css != widget.css) {
      _anteriores = false;
      _preparar_();
    }
  }

  void _preparar_() {
    final e = (widget.html, widget.css, widget.api.base);
    if (widget.html.length + widget.css.length < 60000) {
      _pronto = _preparar(e);
      return;
    }
    _pronto = null;
    compute(_preparar, e).then((p) {
      if (mounted && e.$1 == widget.html && e.$2 == widget.css) setState(() => _pronto = p);
    });
  }

  Future<bool> _abrir(String url) async {
    if (RegExp(r'^mailto:', caseSensitive: false).hasMatch(url)) {
      widget.aoEscrever(url);
      return true;
    }
    final s = _pronto?.suspeitos[url];
    if (s != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Este link leva a outro lugar'),
          content: SizedBox(
            width: 460,
            child: Text('O texto mostra "${s.texto}", mas o endereço de verdade é ${s.destino}. É um truque comum em golpes. Só abra se você confia em quem mandou.'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Abrir mesmo assim')),
            FilledButton(onPressed: () => Navigator.pop(d, false), child: const Text('Não abrir')),
          ],
        ),
      );
      if (ok != true) return true;
    }
    if (mounted) await abrirLink(context, url);
    return true;
  }

  Widget _html(String html) => HtmlWidget(
        html,
        textStyle: const TextStyle(fontSize: 15, height: 1.5, color: Color(0xFF1F1F1F)),
        buildAsync: html.length > 40000,
        factoryBuilder: () => _Fabrica(widget.api),
        onTapUrl: _abrir,
        customWidgetBuilder: (e) {
          if (e.localName == 'img' && e.attributes.containsKey('data-wm-bloqueada')) return InlineCustomWidget(alignment: PlaceholderAlignment.middle, child: _bloqueada(e));
          return null;
        },
      );

  static Widget _bloqueada(dom.Element e) {
    double? n(String k) => double.tryParse((e.attributes[k] ?? '').replaceAll('px', ''));
    final w = (n('width') ?? 28).clamp(24, 600).toDouble(), h = (n('height') ?? 28).clamp(24, 300).toDouble();
    final alt = (e.attributes['alt'] ?? '').trim();
    return Container(
      width: w,
      height: h,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: const Color(0xFFECEEF1), border: Border.all(color: const Color(0xFFB9BFC9))),
      child: w >= 90 && h >= 30
          ? Text(alt.isEmpty ? 'Imagem escondida' : alt, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF555B66)))
          : const Icon(Icons.image_outlined, size: 14, color: Color(0xFF6B7280)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _pronto;
    final Widget miolo;
    if (c == null) {
      miolo = const Padding(padding: EdgeInsets.all(24), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
    } else if (c.vazio) {
      miolo = const Text('Esta mensagem não tem texto.', style: TextStyle(color: Color(0xFF5B616C)));
    } else {
      final ant = c.anterior;
      miolo = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _html(c.html),
        if (ant != null) ...[
          const SizedBox(height: 10),
          if (widget.dobrar && !_anteriores)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF333333),
                    backgroundColor: const Color(0xFFF3F4F6),
                    side: const BorderSide(color: Color(0xFFC9CED6)),
                    shape: const StadiumBorder(),
                    visualDensity: VisualDensity.compact),
                onPressed: () => setState(() => _anteriores = true),
                child: const Text('Mostrar as mensagens anteriores'),
              ),
            )
          else
            _html(ant),
        ],
      ]);
    }
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      // O papel é branco nos dois modos: o link usa o azul de sempre, e não a cor clara do modo escuro.
      child: Theme(data: _papel, child: ClipRect(child: SelectionArea(child: miolo))),
    );
  }
}
