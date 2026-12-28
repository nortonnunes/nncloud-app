// O "NN Cloud" no Explorador num Windows de VERDADE no que importa: para o `dart:io`,
// tudo que é da nuvem é um LINK (ponto de nova análise). Aqui cada placeholder é um
// link simbólico para uma pasta/arquivo guardado ao lado — é assim que o Mac e o Linux
// imitam o que o Dart enxerga no Windows.
//
// Caso real (22 a 28/12/2026): a 1.3.2 perguntava ao Dart se a subpasta era uma pasta,
// ouvia "link" e não entrava em nenhuma. Nada do que mudava na nuvem chegava aos
// computadores Windows, e os testes de antes passavam porque a pasta era comum.
//
//   dart test test/sob_demanda_windows_test.dart
@Tags(['links'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:nncloud_motor/motor.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A nuvem de mentira, com as mesmas respostas do servidor (nome repetido, cópia de
/// conflito, conteúdo igual, 404 de item apagado).
class Nuvem {
  int rev = 1, _id = 100;
  final Map<String, Map<String, dynamic>> itens = {};
  final List<(int, String)> log = [];
  final List<String> lixeira = [];
  final List<String> historico = []; // todo conteúdo que já chegou aqui

  Map<String, dynamic> por(String pai, String nome, {bool pasta = false, String conteudo = '', String? id}) {
    final i = id ?? 'i${++_id}';
    itens[i] = {
      'id': i, 'pai': pai, 'nome': nome, 'tipo': pasta ? 'pasta' : 'arquivo',
      'tamanho': pasta ? null : utf8.encode(conteudo).length, 'impressao': pasta ? null : _imp(conteudo),
      'versao': 1, 'criado_ms': 1, 'modificado_ms': 1, 'conteudo': conteudo,
    };
    historico.add(conteudo);
    _mudou(i);
    return itens[i]!;
  }

  static final Map<String, String> _imps = {};
  static String _imp(String c) => _imps[c] ??= 'imp:${c.hashCode}:${c.length}';
  static void ensinar(String conteudo, String hex) => _imps[conteudo] = hex;

  void _mudou(String id) => log.add((++rev, id));
  Map<String, dynamic>? pelonome(String pai, String nome) =>
      itens.values.where((i) => i['pai'] == pai && chaveNome('${i['nome']}') == chaveNome(nome)).firstOrNull;
  void renomear(String id, String nome) {
    itens[id]!['nome'] = nome;
    _mudou(id);
  }

  void mover(String id, String pai) {
    itens[id]!['pai'] = pai;
    _mudou(id);
  }

  void versao(String id, String conteudo) {
    historico.add(conteudo);
    itens[id]!
      ..['versao'] = (itens[id]!['versao'] as int) + 1
      ..['conteudo'] = conteudo
      ..['tamanho'] = utf8.encode(conteudo).length
      ..['impressao'] = _imp(conteudo);
    _mudou(id);
  }

  void apagar(String id) {
    void anda(String pai) {
      for (final f in itens.values.where((i) => i['pai'] == pai).map((i) => '${i['id']}').toList()) {
        anda(f);
        itens.remove(f);
      }
    }

    anda(id); // o registro de mudanças só fala da pasta, não do que está dentro
    itens.remove(id);
    lixeira.add(id);
    _mudou(id);
  }

  List<Map<String, dynamic>> filhos(String pai) => itens.values.where((i) => i['pai'] == pai).toList();
}

/// A API de UM computador.
class ApiDoPc implements Api {
  final Nuvem n;
  final String pc;
  final List<String> chamadas = [];
  bool temArvore = true;
  int esperar = 0; // quantas âncoras recusar com 429
  String cairEm = ''; // cai a rede ao listar esta pasta
  ApiDoPc(this.n, this.pc);

  int quantas(String prefixo) => chamadas.where((c) => c.startsWith(prefixo)).length;

  @override
  Future<Map<String, dynamic>> eu() async => {'meu_drive': {'id': 1}};

  @override
  Future<String> fpAncora() async {
    chamadas.add('ancora');
    if (esperar > 0) {
      esperar--;
      throw const ApiErro(429, 'Espere um pouco.');
    }
    return 'a${n.rev}';
  }

  @override
  Future<Map<String, dynamic>> fpFilhos(String id, int depoisDe) async {
    chamadas.add('filhos $id');
    if (id == cairEm) throw const ApiErro(0, 'Sem conexão', queda: true);
    return {'itens': n.filhos(id), 'proximo': null};
  }

  @override
  Future<Map<String, dynamic>> fpArvore(String id, int depoisDe) async {
    chamadas.add('arvore $id');
    if (!temArvore) throw const ApiErro(404, 'Rota não encontrada.');
    if (id == cairEm) throw const ApiErro(0, 'Sem conexão', queda: true);
    // Páginas de 3, pela ordem de criação — o filho pode vir antes da pasta dele.
    bool abaixo(Map i) {
      var pai = '${i['pai']}';
      while (n.itens.containsKey(pai)) {
        if (pai == id) return true;
        pai = '${n.itens[pai]!['pai']}';
      }
      return pai == id;
    }

    int num(Map i) => int.parse('${i['id']}'.substring(1));
    final todos = n.itens.values.where((i) => '${i['id']}'.startsWith('i') && abaixo(i) && num(i) > depoisDe).toList()
      ..sort((a, b) => num(a).compareTo(num(b)));
    final pag = todos.take(3).toList();
    return {'itens': pag, 'depois_de': pag.isEmpty ? depoisDe : num(pag.last), 'mais': todos.length > 3};
  }

  @override
  Future<Map<String, dynamic>> fpItem(String id) async {
    chamadas.add('item $id');
    if (id == 'meu' || id == 'comigo' || id == 'drives') return {'id': id, 'pai': 'raiz', 'nome': id, 'tipo': 'pasta'};
    return n.itens[id] ?? (throw const ApiErro(404, 'Item não encontrado.'));
  }

  @override
  Future<Map<String, dynamic>> fpMudancas(String ancora) async {
    chamadas.add('mudancas');
    final de = int.parse(ancora.substring(1));
    final ids = {for (final (r, id) in n.log) if (r > de) id};
    return {
      'estado': 'ok',
      'itens': [for (final id in ids) if (n.itens.containsKey(id)) n.itens[id]!],
      'removidos': [for (final id in ids) if (!n.itens.containsKey(id)) id],
      'ancora': 'a${n.rev}', 'mais': false,
    };
  }

  String _pai(Map d) => d['pasta_id'] != null ? 'i${d['pasta_id']}' : (d['espaco_id'] == 1 ? 'meu' : 'e${d['espaco_id']}');

  @override
  Future<Map<String, dynamic>> criarPasta({int? espacoId, int? pastaId, required String nome}) async {
    chamadas.add('pasta $nome');
    final pai = _pai({'espaco_id': espacoId, 'pasta_id': pastaId});
    if (!n.itens.containsKey(pai)) throw const ApiErro(409, 'Esta pasta está na lixeira. Restaure-a antes de colocar algo nela.');
    if (n.pelonome(pai, nome) != null) throw const ApiErro(409, 'Já existe um item com este nome aqui.');
    final f = n.por(pai, nome, pasta: true);
    return {'pasta': {...f, 'id': int.parse('${f['id']}'.substring(1))}};
  }

  @override
  Future<Map<String, dynamic>> iniciarEnvio(Map<String, dynamic> d) async {
    chamadas.add('envio ${d['nome']}');
    final hex = '${d['impressao']}';
    final conteudo = _conteudoDe[hex] ?? '?';
    Nuvem.ensinar(conteudo, hex);
    Map<String, dynamic> r(Map<String, dynamic> i, String? evento) =>
        {'reaproveitado': true, 'item': {...i, 'id': int.parse('${i['id']}'.substring(1))}, 'evento': evento};
    String conflito(String nome) => nomeConflito(nome, pc, DateTime(2026, 12, 28, 10, 0));
    if (d['item_id'] != null) {
      final it = n.itens['i${d['item_id']}'];
      if (it == null) throw const ApiErro(404, 'Item não encontrado.');
      if (it['impressao'] == hex) return r(it, null);
      if (it['versao'] == d['base_versao']) {
        n.versao('${it['id']}', conteudo);
        return r(it, 'arquivo_atualizado');
      }
      return r(n.por('${it['pai']}', _livre('${it['pai']}', conflito('${it['nome']}')), conteudo: conteudo), 'conflito');
    }
    final pai = _pai(d);
    if (!n.itens.containsKey(pai)) throw const ApiErro(404, 'Item não encontrado.');
    final ja = n.pelonome(pai, '${d['nome']}');
    if (ja != null && ja['impressao'] == hex) return r(ja, null);
    final nome = ja == null ? '${d['nome']}' : _livre(pai, conflito('${d['nome']}'));
    return r(n.por(pai, nome, conteudo: conteudo), ja == null ? 'arquivo_enviado' : 'conflito');
  }

  String _livre(String pai, String nome) {
    var x = nome, k = 2;
    while (n.pelonome(pai, x) != null) {
      x = nomeComSufixo(nome, k++);
    }
    return x;
  }

  /// O conteúdo de cada impressão que saiu dos computadores (o servidor o leria do S3).
  static final Map<String, String> _conteudoDe = {};
  static Future<void> saber(String conteudo) async {
    final f = File(p.join(Directory.systemTemp.createTempSync('imp').path, 'x'))..writeAsStringSync(conteudo);
    final hex = (await Impressao.deArquivo(f))!.hex;
    f.parent.deleteSync(recursive: true);
    _conteudoDe[hex] = conteudo;
    Nuvem.ensinar(conteudo, hex);
  }

  static bool conhece(String conteudo) => _conteudoDe.containsValue(conteudo);

  @override
  Future<List<Map<String, dynamic>>> lixeira(List<int> ids, {bool confirmado = false}) async {
    chamadas.add('lixeira ${ids.join(',')}');
    for (final i in ids) {
      if (!n.itens.containsKey('i$i')) throw const ApiErro(404, 'Item não encontrado.');
      n.apagar('i$i');
    }
    return [for (final i in ids) {'id': i, 'ok': true}];
  }

  @override
  Future<Map<String, dynamic>> renomear(int id, String nome) async {
    chamadas.add('renomear i$id $nome');
    final it = n.itens['i$id'] ?? (throw const ApiErro(404, 'Item não encontrado.'));
    final ja = n.pelonome('${it['pai']}', nome);
    if (ja != null && ja['id'] != 'i$id') throw const ApiErro(409, 'Já existe um item com este nome.');
    n.renomear('i$id', nome);
    return n.itens['i$id']!;
  }

  @override
  Future<Map<String, dynamic>> mover(int id, {int? espacoId, int? pastaId}) async {
    final it = n.itens['i$id'] ?? (throw const ApiErro(404, 'Item não encontrado.'));
    final pai = _pai({'espaco_id': espacoId, 'pasta_id': pastaId});
    if (!n.itens.containsKey(pai)) throw const ApiErro(409, 'Esta pasta está na lixeira. Restaure-a antes de colocar algo nela.');
    if (n.pelonome(pai, '${it['nome']}') != null) throw const ApiErro(409, 'Já existe um item com este nome.');
    n.mover('i$id', pai);
    return n.itens['i$id']!;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('ApiDoPc: ${i.memberName}');
}

/// A rede do computador: de vez em quando um pedido não chega ao servidor, ou chega e é a
/// RESPOSTA que se perde (o servidor fez, e o computador não sabe).
class ApiQueCai implements Api {
  final ApiDoPc real;
  int cairEm = 0; // cai no N-ésimo pedido (0 = não cai)
  bool depois = false;
  ApiQueCai(this.real);

  Future<T> _vai<T>(Future<T> Function() f) async {
    if (cairEm > 0 && --cairEm == 0) {
      if (depois) f().ignore();
      throw const ApiErro(0, 'Sem conexão', queda: true);
    }
    return f();
  }

  @override
  Future<Map<String, dynamic>> eu() => _vai(real.eu);
  @override
  Future<String> fpAncora() => _vai(real.fpAncora);
  @override
  Future<Map<String, dynamic>> fpFilhos(String id, int depoisDe) => _vai(() => real.fpFilhos(id, depoisDe));
  @override
  Future<Map<String, dynamic>> fpArvore(String id, int depoisDe) => _vai(() => real.fpArvore(id, depoisDe));
  @override
  Future<Map<String, dynamic>> fpItem(String id) => _vai(() => real.fpItem(id));
  @override
  Future<Map<String, dynamic>> fpMudancas(String ancora) => _vai(() => real.fpMudancas(ancora));
  @override
  Future<Map<String, dynamic>> criarPasta({int? espacoId, int? pastaId, required String nome}) =>
      _vai(() => real.criarPasta(espacoId: espacoId, pastaId: pastaId, nome: nome));
  @override
  Future<Map<String, dynamic>> iniciarEnvio(Map<String, dynamic> d) => _vai(() => real.iniciarEnvio(d));
  @override
  Future<List<Map<String, dynamic>>> lixeira(List<int> ids, {bool confirmado = false}) =>
      _vai(() => real.lixeira(ids, confirmado: confirmado));
  @override
  Future<Map<String, dynamic>> renomear(int id, String nome) => _vai(() => real.renomear(id, nome));
  @override
  Future<Map<String, dynamic>> mover(int id, {int? espacoId, int? pastaId}) =>
      _vai(() => real.mover(id, espacoId: espacoId, pastaId: pastaId));
  @override
  dynamic noSuchMethod(Invocation i) => real.noSuchMethod(i);
}

class Ph {
  String identidade;
  bool emDia = true, hidratado;
  Ph(this.identidade, {this.hidratado = false});
}

/// O Windows de mentira: cada placeholder é um LINK para algo guardado em [guarda].
class Janelas implements NativoNuvem {
  final Directory guarda;
  final Map<String, Ph> ph = {};
  final Set<String> aberto = {}; // aberto no Excel: não muda de nome, não atualiza, não apaga
  final Set<String> naoConverte = {};
  int _n = 0;
  Janelas(this.guarda);
  String k(String c) => p.normalize(c);

  @override
  Future<void> criarPlaceholders(String pasta, List<NovoPlaceholder> itens) async {
    for (final i in itens) {
      final c = k(p.join(pasta, i.nome));
      if (FileSystemEntity.typeSync(c, followLinks: false) != FileSystemEntityType.notFound) continue;
      final alvo = p.join(guarda.path, 'g${++_n}');
      i.pasta ? Directory(alvo).createSync() : File(alvo).writeAsStringSync('');
      Link(c).createSync(alvo);
      ph[c] = Ph(i.identidade, hidratado: i.pasta);
    }
  }

  @override
  Future<EstadoLocal?> estado(String caminho) async {
    final c = k(caminho);
    final t = FileSystemEntity.typeSync(c);
    if (t == FileSystemEntityType.notFound) return null;
    final e = _ph(c);
    final pasta = t == FileSystemEntityType.directory;
    if (e == null) return EstadoLocal(pasta: pasta);
    return EstadoLocal(placeholder: true, emDia: e.emDia, pasta: pasta, hidratado: e.hidratado, identidade: e.identidade);
  }

  // O Windows não diferencia maiúsculas.
  Ph? _ph(String c) => ph[c] ?? ph.entries.where((e) => e.key.toLowerCase() == c.toLowerCase()).firstOrNull?.value;

  @override
  Future<bool> atualizar(String caminho, String identidade,
      {int? tamanho, int? criadoMs, int? modificadoMs, bool desidratar = false}) async {
    final c = k(caminho);
    if (aberto.contains(c)) return false; // o C++ devolve o erro, e a ponte o transforma em false
    final e = _ph(c);
    if (e == null) return false;
    e
      ..identidade = identidade
      ..emDia = true;
    if (desidratar) {
      File(c).writeAsStringSync('');
      e.hidratado = false;
    }
    return true;
  }

  @override
  Future<bool> converter(String caminho, String identidade, {bool desidratar = false}) async {
    final c = k(caminho);
    if (aberto.contains(c) || naoConverte.contains(c)) return false;
    final alvo = p.join(guarda.path, 'g${++_n}');
    if (FileSystemEntity.isDirectorySync(c)) {
      Directory(c).renameSync(alvo);
    } else {
      File(c).renameSync(alvo);
    }
    Link(c).createSync(alvo);
    ph[c] = Ph(identidade, hidratado: true);
    return true;
  }

  @override
  Future<bool> desidratar(String caminho) async => true;
  @override
  Future<bool> marcarEmDia(String caminho) async {
    _ph(k(caminho))?.emDia = true;
    return true;
  }

  @override
  Future<List<EntradaLocal>> varrer(String raiz) async {
    final out = <EntradaLocal>[];
    void anda(String d) {
      for (final nome in nomesDentro(d)) {
        final c = k(p.join(d, nome));
        final pasta = FileSystemEntity.isDirectorySync(c);
        final e = ph[c];
        if (e == null || !e.emDia) out.add(EntradaLocal(c, pasta: pasta, placeholder: e != null, emDia: e?.emDia ?? false));
        if (pasta) anda(c);
      }
    }

    anda(raiz);
    return out;
  }

  @override
  Future<void> mover(String de, String para) async {
    final a = k(de), b = k(para);
    if (aberto.contains(a)) throw FileSystemException('Cannot rename file', a, const OSError('O arquivo já está sendo usado por outro processo.', 32));
    moverNoDisco(a, b);
    final m = <String, Ph>{};
    ph.removeWhere((c, v) {
      if (c != a && !p.isWithin(a, c)) return false;
      m[b + c.substring(a.length)] = v;
      return true;
    });
    ph.addAll(m);
  }

  @override
  Future<void> apagar(String caminho) async {
    final c = k(caminho);
    if (aberto.contains(c)) throw FileSystemException('Cannot delete file', c);
    final l = Link(c);
    if (FileSystemEntity.typeSync(c, followLinks: false) == FileSystemEntityType.link) {
      final alvo = l.targetSync();
      l.deleteSync();
      FileSystemEntity.isDirectorySync(alvo) ? Directory(alvo).deleteSync() : File(alvo).deleteSync();
    } else {
      apagarNoDisco(c);
    }
    ph.remove(c);
  }
}

/// Um computador com o NN Cloud ligado.
class Pc {
  final Directory base;
  final String nome;
  final ApiDoPc api;
  final Janelas win;
  late ProvedorSobDemanda pr;
  final List<EventoSobDemanda> eventos = [];

  Pc(this.base, this.nome, Nuvem n)
      : api = ApiDoPc(n, nome),
        win = Janelas(Directory(p.join(base.path, 'guarda'))..createSync(recursive: true)) {
    Directory(raiz).createSync(recursive: true);
    pr = abrir();
  }

  String get raiz => p.join(base.path, 'NN Cloud');
  late final ApiQueCai rede = ApiQueCai(api);
  File get estado => File(p.join(base.path, 'explorer.json'));
  String c(String rel) => p.normalize(p.join(raiz, rel));

  ProvedorSobDemanda abrir() => pr = ProvedorSobDemanda(
      api: rede, nativo: win, raiz: raiz, arquivoEstado: estado, computador: nome, aoEvento: eventos.add, esperaGravacao: Duration.zero)
    ..carregar();

  /// O que o aplicativo faz a cada 30 s.
  Future<void> ciclo([int vezes = 1]) async {
    for (var i = 0; i < vezes; i++) {
      await pr.sincronizar();
      await pr.conferirDisco();
      if (pr.temPendentes) await pr.processarLocais();
    }
  }

  bool existe(String rel) => FileSystemEntity.typeSync(c(rel)) != FileSystemEntityType.notFound;
  String? id(String rel) => win.ph[c(rel)]?.identidade;
  List<String> nomes(String rel) => nomesDentro(c(rel))..sort();

  /// Abriu o arquivo: o conteúdo desceu.
  void ler(String rel) {
    final e = win.ph[c(rel)]!;
    File(c(rel)).writeAsStringSync('${api.n.itens[idDaIdentidade(e.identidade)]!['conteudo']}');
    e.hidratado = true;
  }

  Future<void> editar(String rel, String texto) async {
    if (!ApiDoPc.conhece(texto)) await ApiDoPc.saber(texto);
    File(c(rel)).writeAsStringSync(texto);
    win.ph[c(rel)]
      ?..emDia = false
      ..hidratado = true;
  }

  Future<void> criar(String rel, String texto) async {
    if (!ApiDoPc.conhece(texto)) await ApiDoPc.saber(texto);
    File(c(rel))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(texto);
  }

  /// Salvar no Excel: o original vira "1A2B3C4D.tmp", o novo entra no lugar e o .tmp é apagado.
  Future<void> salvarOffice(String rel, String texto, {bool apagaTmp = true, String tmp = '224E9F71.tmp'}) async {
    if (!ApiDoPc.conhece(texto)) await ApiDoPc.saber(texto);
    final de = c(rel), t = p.join(p.dirname(de), tmp);
    final i = win.ph[de]!.identidade;
    if (!await pr.aoRenomear(i, de, t)) throw StateError('o Windows recusou o salvar');
    await win.mover(de, t);
    File(de).writeAsStringSync(texto);
    if (apagaTmp && await pr.aoApagar(i, t)) await win.apagar(t);
    pr
      ..localMudou([de])
      ..encerrar(); // sem o temporizador: ele rodaria no meio do passo seguinte do teste
    await pr.processarLocais();
  }
}

void main() {
  late Directory tmp;
  late Nuvem n;
  late Pc pc;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('ncl_win');
    n = Nuvem()
      ..itens.addAll({
        'meu': {'id': 'meu', 'pai': 'raiz', 'nome': 'Meu Drive', 'tipo': 'pasta'},
        'comigo': {'id': 'comigo', 'pai': 'raiz', 'nome': 'Compartilhados comigo', 'tipo': 'pasta'},
        'drives': {'id': 'drives', 'pai': 'raiz', 'nome': 'Drives compartilhados', 'tipo': 'pasta'},
        'e5': {'id': 'e5', 'pai': 'drives', 'nome': 'GERAL', 'tipo': 'pasta'},
      });
    for (final t in ['v1', 'saldo', 'nota']) {
      await ApiDoPc.saber(t);
    }
    n
      ..por('meu', 'Contas', pasta: true, id: 'i1')
      ..por('i1', 'saldo.xlsx', conteudo: 'saldo', id: 'i2')
      ..por('e5', '2026', pasta: true, id: 'i20')
      ..por('i20', 'Dezembro', pasta: true, id: 'i21')
      ..por('i21', 'caixa.xlsx', conteudo: 'v1', id: 'i22')
      ..por('i21', 'nota.pdf', conteudo: 'nota', id: 'i23')
      ..por('comigo', 'Ana', pasta: true, id: 'i30')
      ..por('i30', 'lista.txt', conteudo: 'nota', id: 'i31');
    pc = Pc(Directory(p.join(tmp.path, 'pc')), 'PC-1', n);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  const caixa = 'Drives compartilhados/GERAL/2026/Dezembro/caixa.xlsx';
  const dez = 'Drives compartilhados/GERAL/2026/Dezembro';

  test('a imitação é fiel: para o Dart, a pasta e o arquivo da nuvem são links', () async {
    await pc.ciclo();
    expect(FileSystemEntity.typeSync(pc.c(dez), followLinks: false), FileSystemEntityType.link);
    expect(FileSystemEntity.typeSync(pc.c(caixa), followLinks: false), FileSystemEntityType.link);
    // (No Windows o `File.renameSync` recusaria este arquivo; no Mac e no Linux, não.)
    moverNoDisco(pc.c(caixa), '${pc.c(caixa)}2');
    expect(FileSystemEntity.typeSync('${pc.c(caixa)}2', followLinks: false), FileSystemEntityType.link);
    expect(File('${pc.c(caixa)}2').existsSync(), isTrue);
  });

  test('"." e ".." da listagem do Windows ficam de fora', () {
    expect(semPontos(['.', '..', 'a', '..b', '.oculto', '']), ['a', '..b', '.oculto']);
  });

  group('a árvore inteira', () {
    test('entra em TODAS as pastas (a 1.3.2 parava na raiz)', () async {
      await pc.ciclo();
      expect(pc.existe('Meu Drive/Contas/saldo.xlsx'), isTrue);
      expect(pc.existe(caixa), isTrue);
      expect(pc.existe('Compartilhados comigo/Ana/lista.txt'), isTrue);
      expect(pc.pr.indice['i22'], caixa);
      expect(pc.eventos.where((e) => e.tipo == 'problema'), isEmpty);
    });

    test('um drive vem em poucos pedidos, não um por pasta', () async {
      await pc.ciclo();
      expect(pc.api.quantas('filhos'), 3, reason: 'só a raiz, comigo e drives: ${pc.api.chamadas}');
      expect(pc.api.quantas('arvore meu'), 1);
      expect(pc.api.quantas('arvore e5'), 2, reason: 'duas páginas');
    });

    test('servidor sem a listagem inteira: vai pasta a pasta e pergunta uma vez só', () async {
      pc.api.temArvore = false;
      await pc.ciclo();
      expect(pc.existe(caixa), isTrue);
      expect(pc.api.quantas('arvore'), 1);
      expect(pc.api.quantas('filhos i21'), 1);
    });

    test('quem vem da 1.3.2 faz UMA volta completa ao atualizar, e depois só as mudanças', () async {
      // O que a 1.3.2 deixou: âncora em dia e o índice só com as pastas de cima. No disco,
      // a versão velha de um arquivo e um que já saiu da nuvem.
      await pc.ciclo();
      n.versao('i22', 'v2');
      n.apagar('i23');
      pc.estado.writeAsStringSync(jsonEncode({
        'ancora': 'a${n.rev}',
        'indice': {'raiz': '', 'meu': 'Meu Drive', 'comigo': 'Compartilhados comigo', 'drives': 'Drives compartilhados'},
        'completo_em': DateTime.now().toIso8601String(),
        'refazer': {},
      }));
      pc.abrir();
      pc.api.chamadas.clear();
      expect(pc.pr.completoVencido, isTrue);
      await pc.ciclo();
      expect(pc.api.quantas('ancora'), 1);
      expect(pc.id(caixa), 'i22:2', reason: 'o que mudou enquanto a 1.3.2 não via chega agora');
      expect(pc.existe('$dez/nota.pdf'), isFalse);
      pc.api.chamadas.clear();
      await pc.ciclo(3);
      expect(pc.api.chamadas.toSet(), {'mudancas'});
      pc.abrir();
      expect(pc.pr.completoVencido, isFalse, reason: 'abrir de novo não repete');
    });

    test('o servidor pede para esperar (429): as mudanças continuam chegando e a volta sai depois', () async {
      await pc.ciclo();
      pc.api
        ..esperar = 2
        ..chamadas.clear();
      n.por('i21', 'novo.txt', conteudo: 'nota', id: 'i40');
      await pc.pr.sincronizar(completo: true);
      expect(pc.existe('$dez/novo.txt'), isTrue);
      expect(pc.api.quantas('arvore'), 0);
      await pc.pr.sincronizar();
      await pc.pr.sincronizar();
      expect(pc.api.quantas('arvore e5'), greaterThan(0), reason: 'na vez dela, a volta acontece');
    });

    test('caiu a rede no meio: o índice não encolhe e a próxima vez faz a volta inteira', () async {
      await pc.ciclo();
      final antes = Map.of(pc.pr.indice);
      pc.api.cairEm = 'e5';
      await expectLater(pc.pr.sincronizar(completo: true), throwsA(isA<ApiErro>()));
      expect(pc.pr.indice, antes);
      pc.abrir();
      expect(pc.pr.completoVencido, isFalse, reason: 'o arquivo gravado é o da última volta que terminou');
      pc.api.cairEm = '';
      await pc.pr.sincronizar(completo: true);
      expect(pc.pr.completoVencido, isFalse);
    });
  });

  group('mudanças na nuvem', () {
    setUp(() async {
      await pc.ciclo();
      pc.api.chamadas.clear();
    });

    test('arquivo novo, versão nova e exclusão chegam sem listar pasta nenhuma', () async {
      n
        ..por('i21', 'novo.txt', conteudo: 'nota', id: 'i40')
        ..versao('i22', 'v2')
        ..apagar('i23');
      await pc.ciclo();
      expect(pc.nomes(dez), ['caixa.xlsx', 'novo.txt']);
      expect(pc.id(caixa), 'i22:2');
      expect(pc.api.chamadas.toSet(), {'mudancas'});
    });

    test('pasta nova com tudo dentro', () async {
      n
        ..por('e5', '2027', pasta: true, id: 'i50')
        ..por('i50', 'Janeiro', pasta: true, id: 'i51')
        ..por('i51', 'a.txt', conteudo: 'nota', id: 'i52');
      await pc.ciclo();
      expect(pc.existe('Drives compartilhados/GERAL/2027/Janeiro/a.txt'), isTrue);
      expect(pc.api.quantas('ancora'), 0);
    });

    test('mudou numa pasta que não está no índice: pergunta só pelas de cima, sem volta completa', () async {
      for (final id in ['i20', 'i21', 'i22', 'i23']) {
        pc.pr.indice.remove(id);
      }
      n.versao('i22', 'v2');
      await pc.ciclo();
      expect(pc.id(caixa), 'i22:2');
      expect(pc.api.quantas('ancora'), 0);
      expect(pc.api.quantas('item'), 2, reason: '${pc.api.chamadas}');
      expect(pc.api.quantas('filhos') + pc.api.quantas('arvore'), 0);
    });

    test('renomear e mover levam o arquivo, sem baixar de novo', () async {
      pc.ler(caixa);
      n
        ..renomear('i22', 'caixa final.xlsx')
        ..mover('i22', 'i1');
      await pc.ciclo();
      expect(pc.existe(caixa), isFalse);
      expect(File(pc.c('Meu Drive/Contas/caixa final.xlsx')).readAsStringSync(), 'v1');
      expect(pc.id('Meu Drive/Contas/caixa final.xlsx'), 'i22:1');
    });

    test('renomear uma pasta leva o conteúdo e o índice', () async {
      pc.ler(caixa);
      n.renomear('i21', '12 - Dezembro');
      await pc.ciclo();
      const novo = 'Drives compartilhados/GERAL/2026/12 - Dezembro/caixa.xlsx';
      expect(File(pc.c(novo)).readAsStringSync(), 'v1');
      expect(pc.pr.indice['i22'], novo);
      expect(pc.api.quantas('ancora'), 0);
    });

    test('só mudou maiúscula/minúscula: sem volta completa', () async {
      n.renomear('i22', 'CAIXA.xlsx');
      await pc.ciclo();
      expect(pc.nomes(dez), contains('CAIXA.xlsx'));
      expect(pc.api.quantas('ancora'), 0);
    });

    test('um toma o nome do outro na mesma leva', () async {
      n
        ..renomear('i22', 'x.tmp0')
        ..renomear('i23', 'caixa.xlsx')
        ..renomear('i22', 'nota.pdf');
      await pc.ciclo(2);
      expect(pc.id(caixa), 'i23:1');
      expect(pc.id('$dez/nota.pdf'), 'i22:1');
      expect(pc.api.quantas('ancora'), 0);
    });

    test('apagado e recriado com o mesmo nome (o "Salvar" de um app antigo em outro computador)', () async {
      n
        ..apagar('i22')
        ..por('i21', 'caixa.xlsx', conteudo: 'v2', id: 'i60');
      await pc.ciclo();
      expect(pc.id(caixa), 'i60:1');
      expect(pc.api.quantas('ancora'), 0, reason: '${pc.api.chamadas}');
      pc.api.chamadas.clear();
      await pc.ciclo(3);
      expect(pc.api.chamadas.toSet(), {'mudancas'}, reason: 'e não fica relistando');
    });

    test('o arquivo está aberto aqui quando chega a versão nova: avisa, e entra quando fechar', () async {
      pc.win.aberto.add(pc.c(caixa));
      n.versao('i22', 'v2');
      await pc.ciclo();
      expect(pc.id(caixa), 'i22:1');
      expect(pc.pr.problemas.keys, [caixa]);
      expect(pc.pr.problemas[caixa], contains('aberto em outro programa'));
      pc.win.aberto.clear();
      await pc.pr.revisarAgora();
      expect(pc.id(caixa), 'i22:2');
      expect(pc.pr.problemas, isEmpty, reason: 'resolvido: sai da tela de problemas');
    });
  });

  group('daqui para a nuvem', () {
    setUp(() async {
      await pc.ciclo();
      pc.api.chamadas.clear();
    });

    test('arquivo e pasta novos sobem uma vez só', () async {
      await pc.criar('$dez/Recibos/r1.txt', 'recibo 1');
      await pc.ciclo(3);
      final pasta = n.pelonome('i21', 'Recibos')!;
      expect(n.pelonome('${pasta['id']}', 'r1.txt')!['conteudo'], 'recibo 1');
      expect(pc.api.quantas('pasta'), 1);
      expect(pc.api.quantas('envio'), 1);
      expect(pc.api.quantas('ancora'), 0);
    });

    test('pasta com o nome de uma que JÁ está na nuvem: as duas viram a mesma', () async {
      n
        ..por('i21', 'RECIBOS', pasta: true, id: 'i70')
        ..por('i70', 'da nuvem.txt', conteudo: 'nota', id: 'i71')
        ..por('i70', 'igual.txt', conteudo: 'saldo', id: 'i72');
      await pc.criar('$dez/Recibos/daqui.txt', 'só daqui');
      await pc.criar('$dez/Recibos/igual.txt', 'saldo');
      await pc.pr.conferirDisco();
      expect(pc.api.quantas('pasta'), 1);
      expect(pc.nomes(dez), contains('RECIBOS'));
      await pc.ciclo(4);
      expect(pc.api.quantas('pasta'), 1, reason: 'antes: uma tentativa recusada a cada 30 s, para sempre');
      expect(n.filhos('i70').map((i) => i['nome']).toSet(), {'da nuvem.txt', 'igual.txt', 'daqui.txt'},
          reason: 'o arquivo igual não vira cópia');
      expect(pc.id('$dez/RECIBOS/igual.txt'), 'i72:1');
      expect(pc.pr.problemas, isEmpty);
    });

    test('o Windows não deixa ligar a pasta: os arquivos dela sobem mesmo assim, sem repetir pedidos', () async {
      pc.win.naoConverte.add(pc.c('$dez/Presa'));
      await pc.criar('$dez/Presa/a.txt', 'a');
      await pc.ciclo(5);
      expect(pc.api.quantas('pasta'), 1);
      expect(pc.api.quantas('envio'), 1);
      expect(n.pelonome('${n.pelonome('i21', 'Presa')!['id']}', 'a.txt'), isNotNull);
      pc.win.naoConverte.clear();
      await pc.ciclo();
      expect(pc.id('$dez/Presa'), n.pelonome('i21', 'Presa')!['id']);
    });

    test('arquivo com o nome de uma PASTA da nuvem é problema, e não insiste a cada ciclo', () async {
      n.por('i1', 'Misto', conteudo: 'nota', id: 'i80');
      await pc.criar('Meu Drive/Contas/Misto/dentro.txt', 'x');
      await pc.pr.conferirDisco();
      final t = pc.api.quantas('pasta');
      expect(t, 1);
      await pc.pr.conferirDisco();
      await pc.pr.conferirDisco();
      expect(pc.api.quantas('pasta'), 1, reason: 'nem por causa do arquivo que está dentro dela');
      expect(pc.pr.problemas.keys, ['Meu Drive/Contas/Misto']);
    });

    test('editado aqui e recriado na nuvem: UMA cópia de conflito, mesmo com o arquivo aberto', () async {
      pc.ler(caixa);
      n
        ..apagar('i22')
        ..por('i21', 'caixa.xlsx', conteudo: 'v2', id: 'i60');
      await pc.editar(caixa, 'edição daqui');
      pc.win.aberto.add(pc.c(caixa)); // dá para ler, não para renomear
      await pc.ciclo(6);
      List<String> copias() => [for (final i in n.filhos('i21')) if ('${i['nome']}'.contains('conflito')) '${i['nome']}'];
      expect(copias(), hasLength(1), reason: 'antes: uma por ciclo');
      expect(n.itens['i60']!['conteudo'], 'v2', reason: 'a da nuvem não foi tocada');
      pc.win.aberto.clear();
      await pc.pr.revisarAgora();
      await pc.ciclo(3);
      expect(copias(), hasLength(1));
      expect(pc.id(caixa), 'i60:1');
      expect(pc.nomes(dez), containsAll([copias().single, 'caixa.xlsx']));
      expect(pc.api.quantas('ancora'), 0);
    });

    test('os dois lados mudaram: a daqui vira a cópia e o original volta', () async {
      pc.ler(caixa);
      n.versao('i22', 'v2');
      await pc.editar(caixa, 'edição daqui');
      await pc.pr.conferirDisco();
      await pc.ciclo(3);
      final copia = n.filhos('i21').firstWhere((i) => '${i['nome']}'.contains('conflito de PC-1'));
      expect(copia['conteudo'], 'edição daqui');
      expect(pc.id(caixa), 'i22:2');
      expect(pc.id('$dez/${copia['nome']}'), '${copia['id']}:1');
      expect(pc.api.quantas('envio'), 1);
    });

    test('a pasta foi para a lixeira com um arquivo editado aqui dentro: ela volta com ele', () async {
      pc.ler(caixa);
      await pc.editar(caixa, 'edição daqui');
      n.apagar('i20'); // 2026, com Dezembro e tudo
      await pc.ciclo(4);
      final ano = n.pelonome('e5', '2026')!, mes = n.pelonome('${ano['id']}', 'Dezembro')!;
      expect(n.filhos('${mes['id']}').map((i) => i['conteudo']), ['edição daqui'], reason: 'só o que foi editado; o resto segue na lixeira');
      expect(pc.nomes(dez), ['caixa.xlsx']);
      expect(pc.id(dez), mes['id']);
      expect(pc.pr.problemas, isEmpty);
    });

    test('nunca renomeia por cima de outro arquivo daqui', () async {
      pc.ler(caixa);
      final nome = nomeConflito('caixa.xlsx', 'PC-1', DateTime(2026, 12, 28, 10, 0));
      await pc.criar('$dez/$nome', 'ainda não subiu');
      File(pc.c('$dez/$nome')).setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1))); // sendo gravado
      n.versao('i22', 'v2');
      await pc.editar(caixa, 'edição daqui');
      await pc.pr.conferirDisco();
      expect(File(pc.c('$dez/$nome')).readAsStringSync(), 'ainda não subiu');
      File(pc.c('$dez/$nome')).setLastModifiedSync(DateTime.now());
      await pc.ciclo(4);
      expect(n.historico, containsAll(['ainda não subiu', 'edição daqui']));
      expect(pc.id(caixa), 'i22:2');
    });

    test('só na nuvem e fora de "em dia" (mudou um atributo): marca de novo, sem ler o arquivo', () async {
      pc.win.ph[pc.c(caixa)]!.emDia = false;
      await pc.ciclo(2);
      expect(pc.api.quantas('envio'), 0);
      expect(pc.win.ph[pc.c(caixa)]!.emDia, isTrue);
    });
  });

  group('salvar no Office', () {
    setUp(() async {
      await pc.ciclo();
      pc.ler(caixa);
      pc.api.chamadas.clear();
    });

    test('é uma versão nova do MESMO arquivo; nada vai para a lixeira', () async {
      await pc.salvarOffice(caixa, 'v2');
      await pc.salvarOffice(caixa, 'v3', tmp: '9C01AB22.tmp');
      await pc.ciclo(2);
      expect(n.itens['i22']!['conteudo'], 'v3');
      expect(n.itens['i22']!['versao'], 3);
      expect(n.itens['i22']!['nome'], 'caixa.xlsx');
      expect(n.lixeira, isEmpty);
      expect(n.filhos('i21'), hasLength(2));
      expect(pc.id(caixa), 'i22:3');
      expect(pc.api.quantas('renomear'), 0);
      expect(pc.api.quantas('ancora'), 0);
    });

    test('os outros computadores recebem a versão, sem conflito', () async {
      final outro = Pc(Directory(p.join(tmp.path, 'pc2')), 'NNRh', n);
      await outro.ciclo();
      outro.ler(caixa);
      await pc.salvarOffice(caixa, 'v2');
      await outro.ciclo();
      expect(outro.id(caixa), 'i22:2');
      await outro.salvarOffice(caixa, 'v3');
      await pc.ciclo();
      expect(pc.id(caixa), 'i22:3');
      expect(n.filhos('i21'), hasLength(2));
    });

    test('nome temporário sem extensão (Excel) e o do Word', () async {
      await pc.salvarOffice(caixa, 'v2', tmp: '4F2A9C00');
      await pc.salvarOffice(caixa, 'v3', tmp: '~WRL0003.tmp');
      expect(n.itens['i22']!['versao'], 3);
      expect(n.lixeira, isEmpty);
    });

    test('o programa desiste e devolve o nome: a nuvem nem fica sabendo', () async {
      final de = pc.c(caixa), t = p.join(p.dirname(de), '224E9F71.tmp');
      expect(await pc.pr.aoRenomear('i22:1', de, t), isTrue);
      await pc.win.mover(de, t);
      expect(await pc.pr.aoRenomear('i22:1', t, de), isTrue);
      await pc.win.mover(t, de);
      await pc.ciclo();
      expect(pc.api.quantas('renomear'), 0);
      expect(pc.id(caixa), 'i22:1');
      expect(n.itens['i22']!['nome'], 'caixa.xlsx');
    });

    test('ficou uma sobra .tmp e alguém a apaga: o arquivo de verdade NÃO vai para a lixeira', () async {
      await pc.salvarOffice(caixa, 'v2', apagaTmp: false);
      pc.abrir(); // o aplicativo reabriu: não lembra mais do salvar
      await pc.ciclo();
      final t = p.join(pc.c(dez), '224E9F71.tmp');
      expect(await pc.pr.aoApagar('i22:1', t), isTrue);
      expect(n.itens.containsKey('i22'), isTrue);
      expect(n.lixeira, isEmpty);
    });

    test('nada apareceu no lugar: a revisão devolve o arquivo da nuvem', () async {
      final de = pc.c(caixa), t = p.join(p.dirname(de), '224E9F71.tmp');
      await pc.pr.aoRenomear('i22:1', de, t);
      await pc.win.mover(de, t);
      await pc.pr.revisarAgora();
      expect(pc.existe(caixa), isFalse, reason: 'no primeiro minuto não ocupa o nome: o programa pode estar salvando');
      pc.abrir();
      await pc.pr.revisarAgora();
      expect(pc.id(caixa), 'i22:1');
      expect(n.lixeira, isEmpty);
    });

    test('renomear de verdade continua indo para a nuvem', () async {
      final para = p.join(pc.c(dez), 'caixa 2026.xlsx');
      expect(await pc.pr.aoRenomear('i22:1', pc.c(caixa), para), isTrue);
      expect(n.itens['i22']!['nome'], 'caixa 2026.xlsx');
      final so = p.join(pc.c(dez), '20241231');
      await pc.pr.aoRenomear('i22:1', para, so);
      expect(n.itens['i22']!['nome'], '20241231', reason: 'só números não é nome temporário');
    });

    test('apagar de verdade vai para a lixeira', () async {
      expect(await pc.pr.aoApagar('i22:1', pc.c(caixa)), isTrue);
      expect(n.lixeira, ['i22']);
    });
  });

  // Casos que o teste ao acaso (abaixo) encontrou.
  group('o que o acaso achou', () {
    setUp(() async {
      await pc.ciclo();
      pc.api.chamadas.clear();
    });

    test('fechou o app logo depois de enviar: o que for apagado na nuvem depois sai daqui', () async {
      await pc.criar('$dez/novo.xlsx', 'daqui');
      await pc.pr.conferirDisco();
      final id = '${n.pelonome('i21', 'novo.xlsx')!['id']}';
      pc.abrir();
      n.apagar(id);
      await pc.ciclo();
      expect(pc.nomes(dez), ['caixa.xlsx', 'nota.pdf']);
    });

    test('caiu a rede com a pasta nova já criada e ainda vazia: ela se completa no próximo ciclo', () async {
      final novo = n.por('e5', '2027', pasta: true)['id'];
      n.por('$novo', 'jan.xlsx', conteudo: 'v1');
      pc.rede.cairEm = 2; // as mudanças chegam; a listagem da pasta nova não
      await expectLater(pc.ciclo(), throwsA(isA<ApiErro>()));
      pc.abrir();
      await pc.ciclo(2);
      expect(pc.nomes('Drives compartilhados/GERAL/2027'), ['jan.xlsx']);
      expect(pc.api.quantas('ancora'), 0);
    });

    test('mudou de pasta na nuvem enquanto era editado aqui: a versão sobe e ele vai para a pasta nova', () async {
      pc.ler(caixa);
      await pc.editar(caixa, 'edição daqui');
      n.mover('i22', 'i1');
      pc.rede.cairEm = 1;
      await expectLater(pc.pr.sincronizar(), throwsA(isA<ApiErro>()));
      await pc.pr.conferirDisco();
      await pc.ciclo(2);
      expect(pc.existe(caixa), isFalse);
      expect(pc.id('Meu Drive/Contas/caixa.xlsx'), 'i22:2');
      expect(n.itens['i22']!['conteudo'], 'edição daqui');
    });

    test('mudou de pasta com ele aberto aqui, e a pasta nova foi apagada: sai do disco', () async {
      pc.win.aberto.add(pc.c(caixa));
      n.mover('i22', 'i1');
      await pc.ciclo();
      expect(pc.existe(caixa), isTrue);
      n.apagar('i1');
      await pc.ciclo();
      pc.win.aberto.clear();
      await pc.pr.revisarAgora();
      expect(pc.existe(caixa), isFalse);
    });

    test('uma pasta toma o nome de outra apagada, que tinha algo por subir aqui', () async {
      n.por('e5', 'B', pasta: true, id: 'i40');
      n.por('i40', 'b.xlsx', conteudo: 'v1', id: 'i41');
      await pc.ciclo();
      await pc.criar('$dez/daqui.xlsx', 'só daqui');
      n
        ..apagar('i20')
        ..renomear('i40', '2026')
        ..por('i40', 'c.xlsx', conteudo: 'v1');
      await pc.ciclo(4);
      const f = 'Drives compartilhados/GERAL';
      expect(pc.nomes(f), ['2026']);
      expect(pc.nomes('$f/2026'), ['Dezembro', 'b.xlsx', 'c.xlsx']);
      expect(pc.nomes('$f/2026/Dezembro'), ['daqui.xlsx']);
      expect(n.historico, contains('só daqui'));
    });
  });

  // Dois computadores e a nuvem mexendo ao mesmo tempo, com arquivos abertos no meio. No
  // fim, com tudo fechado, o disco dos dois tem de ser igual à nuvem — e nada do que
  // alguém escreveu pode ter sumido.
  test('uso ao acaso: os dois computadores terminam iguais à nuvem, sem perder nada', () async {
    final sementes = int.tryParse(Platform.environment['NCL_SEMENTES'] ?? '') ?? 25;
    final uma = int.tryParse(Platform.environment['NCL_SEMENTE'] ?? '');   // repete uma só, com os eventos
    if (uma != null) return _aoAcaso(uma, contar: true);
    final de = int.tryParse(Platform.environment['NCL_DE'] ?? '') ?? 1;   // para dividir em partes
    for (var semente = de; semente < de + sementes; semente++) {
      await _aoAcaso(semente);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

Future<void> _aoAcaso(int semente, {bool contar = false}) async {
  final r = Random(semente);
  final tmp = Directory.systemTemp.createTempSync('ncl_acaso');
  final n = Nuvem()
    ..itens.addAll({
      'meu': {'id': 'meu', 'pai': 'raiz', 'nome': 'Meu Drive', 'tipo': 'pasta'},
      'comigo': {'id': 'comigo', 'pai': 'raiz', 'nome': 'Compartilhados comigo', 'tipo': 'pasta'},
      'drives': {'id': 'drives', 'pai': 'raiz', 'nome': 'Drives compartilhados', 'tipo': 'pasta'},
      'e5': {'id': 'e5', 'pai': 'drives', 'nome': 'FIN', 'tipo': 'pasta'},
    });
  final passos = <String>[];
  final escritos = <String>{}; // tudo o que alguém escreveu num computador
  final descartados = <String>{}; // o que a própria pessoa trocou ou apagou antes de subir
  var texto = 0;
  Future<String> novoTexto() async {
    final t = 's$semente-t${++texto}';
    await ApiDoPc.saber(t);
    return t;
  }

  const nomesP = ['A', 'B', 'C'], nomesA = ['x.xlsx', 'y.xlsx', 'z.docx'];
  for (final a in nomesP) {
    final d = n.por('e5', a, pasta: true);
    for (final b in nomesA) {
      if (r.nextBool()) n.por('${d['id']}', b, conteudo: await novoTexto());
    }
  }
  final pcs = [for (final x in ['PC1', 'PC2']) Pc(Directory(p.join(tmp.path, x)), x, n)];
  for (final x in pcs) {
    await x.ciclo();
  }
  const base = 'Drives compartilhados/FIN';
  List<String> arquivos(Pc x) => [
        for (final id in x.win.ph.entries)
          if (id.key.startsWith(p.normalize(x.c(base))) && FileSystemEntity.isFileSync(id.key)) p.relative(id.key, from: x.raiz),
      ]..sort();
  T? um<T>(List<T> l) => l.isEmpty ? null : l[r.nextInt(l.length)];
  List<Map<String, dynamic>> naNuvem(bool pasta) => n.itens.values
      .where((i) => '${i['id']}'.startsWith('i') && (i['tipo'] == 'pasta') == pasta)
      .toList();

  void descarta(Pc x, String rel) {
    if (x.win.ph[x.c(rel)]?.emDia != true) descartados.add(File(x.c(rel)).readAsStringSync());
  }

  final quantos = 20 + r.nextInt(60);
  for (var k = 0; k < quantos; k++) {
    final x = pcs[r.nextInt(2)];
    switch (r.nextInt(21)) {
      case 17:
        x.rede
          ..cairEm = 1 + r.nextInt(5)
          ..depois = r.nextBool();
        passos.add('${x.nome} a rede vai cair no pedido ${x.rede.cairEm} (${x.rede.depois ? 'a resposta se perde' : 'não chega'})');
      case 18:
        final c = x.c('$base/${um(nomesP)}/${um(nomesA)}');
        x.win.naoConverte.contains(c) ? x.win.naoConverte.remove(c) : x.win.naoConverte.add(c);
        passos.add('${x.nome} liga/não liga ${p.relative(c, from: x.raiz)}');
      case 12:
        final d = um(naNuvem(true));
        if (d != null && r.nextInt(3) == 0) {
          n.apagar('${d['id']}');
          passos.add('nuvem apagar PASTA ${d['id']} ${d['nome']}');
        } else {
          final nome = um(nomesP)!;
          if (n.pelonome('e5', nome) == null) {
            passos.add('nuvem criar pasta $nome ${n.por('e5', nome, pasta: true)['id']}');
          }
        }
      case 13:
        final a = um(arquivos(x));
        if (a != null && !x.win.aberto.contains(x.c(a))) {
          descarta(x, a);
          final ok = await x.pr.aoApagar(x.win.ph[x.c(a)]!.identidade, x.c(a));
          if (ok) await x.win.apagar(x.c(a));
          passos.add('${x.nome} apagar $a ($ok)');
        }
      case 14:
        final a = um(arquivos(x));
        final para = a == null ? '' : '$base/${um(nomesP)}/${um(nomesA)}';
        if (a != null && !x.win.aberto.contains(x.c(a)) && !x.existe(para) && x.existe(p.dirname(para))) {
          final ok = await x.pr.aoRenomear(x.win.ph[x.c(a)]!.identidade, x.c(a), x.c(para));
          if (ok) await x.win.mover(x.c(a), x.c(para));
          passos.add('${x.nome} renomear $a para $para ($ok)');
        }
      case 15:
        final a = um([for (final d in nomesP) if (x.win.ph.containsKey(x.c('$base/$d'))) d]), b = um(nomesP)!;
        if (a != null && !x.existe('$base/$b') && !x.win.aberto.any((f) => p.isWithin(x.c('$base/$a'), f))) {
          final ok = await x.pr.aoRenomear(x.win.ph[x.c('$base/$a')]!.identidade, x.c('$base/$a'), x.c('$base/$b'));
          if (ok) await x.win.mover(x.c('$base/$a'), x.c('$base/$b'));
          passos.add('${x.nome} renomear PASTA $a para $b ($ok)');
        }
      case 16:
        x.abrir();
        passos.add('${x.nome} reabriu o aplicativo');
      case 0:
        final f = um(naNuvem(false));
        if (f != null) {
          n.versao('${f['id']}', await novoTexto());
          passos.add('nuvem versao ${f['id']}');
        }
      case 1:
        final f = um(naNuvem(false)), d = um(naNuvem(true));
        if (f != null && d != null && n.pelonome('${d['id']}', '${f['nome']}') == null) {
          n.mover('${f['id']}', '${d['id']}');
          passos.add('nuvem mover ${f['id']} para ${d['id']}');
        }
      case 2:
        final f = um([...naNuvem(false), ...naNuvem(true)]);
        final nome = f == null ? '' : (f['tipo'] == 'pasta' ? um(nomesP)! : um(nomesA)!);
        if (f != null && n.pelonome('${f['pai']}', nome) == null) {
          n.renomear('${f['id']}', nome);
          passos.add('nuvem renomear ${f['id']} $nome');
        }
      case 3:
        final f = um(naNuvem(false));
        if (f != null) {
          n.apagar('${f['id']}');
          passos.add('nuvem apagar ${f['id']}');
        }
      case 4 || 5:
        final t = await novoTexto(); // antes de escolher: há envio em segundo plano
        final a = um(arquivos(x));
        if (a != null && !x.win.aberto.contains(x.c(a))) {
          descarta(x, a);
          await x.editar(a, t);
          escritos.add(t);
          passos.add('${x.nome} editar $a = $t');
        }
      case 6 || 7:
        final t = await novoTexto(); // antes de escolher: há envio em segundo plano
        final a = um(arquivos(x));
        if (a != null && !x.win.aberto.contains(x.c(a))) {
          descarta(x, a);
          await x.salvarOffice(a, t);
          escritos.add(t);
          passos.add('${x.nome} office $a = $t');
        }
      case 8:
        final d = um(nomesP)!, a = um(nomesA)!;
        if (!x.existe('$base/$d/$a') && FileSystemEntity.typeSync(x.c('$base/$d')) != FileSystemEntityType.file) {
          final t = await novoTexto();
          await x.criar('$base/$d/$a', t);
          escritos.add(t);
          passos.add('${x.nome} criar $d/$a = $t');
        }
      case 9:
        final a = um(arquivos(x));
        if (a != null) {
          x.win.aberto.contains(x.c(a)) ? x.win.aberto.remove(x.c(a)) : x.win.aberto.add(x.c(a));
          passos.add('${x.nome} abrir/fechar $a');
        }
      default:
        try {
          await x.ciclo();
          passos.add('${x.nome} ciclo');
        } on ApiErro catch (e) {
          if (!e.transitorio) rethrow;
          passos.add('${x.nome} ciclo (sem rede)');
        }
    }
  }
  for (final x in pcs) {
    x.win.aberto.clear();
    x.win.naoConverte.clear();
    x.rede.cairEm = 0;
  }
  for (var v = 0; v < 6; v++) {
    for (final x in pcs) {
      await x.ciclo();
      await x.pr.revisarAgora();
    }
  }
  if (contar) {
    for (final x in pcs) {
      print('--- ${x.nome}\n${x.eventos.join('\n')}\n${x.api.chamadas.where((c) => c != 'mudancas').join(' | ')}');
    }
    print('lixeira ${n.lixeira}; historico ${n.historico}');
  }
  Map<String, String> daNuvem() {
    final out = <String, String>{};
    void anda(String pai, String rel) {
      for (final i in n.filhos(pai)) {
        final c = rel.isEmpty ? '${i['nome']}' : '$rel/${i['nome']}';
        out[c] = i['tipo'] == 'pasta' ? '${i['id']}' : '${i['id']}:${i['versao']}';
        if (i['tipo'] == 'pasta') anda('${i['id']}', c);
      }
    }

    anda('raiz', '');
    return out;
  }

  Map<String, String> doPc(Pc x) => {
        for (final e in x.win.ph.entries)
          if (!e.key.endsWith('.tmp')) p.split(p.relative(e.key, from: x.raiz)).join('/'): e.value.identidade,
      };
  final nuvem = daNuvem();
  for (final x in pcs) {
    expect(doPc(x), nuvem, reason: 'semente $semente, ${x.nome}\n${passos.join('\n')}');
    expect(await x.win.varrer(x.raiz), isEmpty, reason: 'semente $semente, ${x.nome}: ficou algo sem subir\n${passos.join('\n')}');
    expect(x.api.quantas('ancora'), 1, reason: 'semente $semente: nenhuma volta completa além da primeira');
  }
  expect(escritos.difference(n.historico.toSet()).difference(descartados), isEmpty,
      reason: 'semente $semente: alguém perdeu o que escreveu\n${passos.join('\n')}');
  tmp.deleteSync(recursive: true);
}
