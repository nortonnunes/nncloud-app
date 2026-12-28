// "NN Cloud" SOB DEMANDA no Windows (Cloud Files API): o cérebro, em Dart puro.
//
// O Explorer mostra a pasta `%USERPROFILE%\NN Cloud` com Meu Drive, Compartilhados
// comigo e Drives compartilhados. Cada arquivo é um PLACEHOLDER: aparece com nome,
// tamanho e data, e só desce quando alguém o abre (o Windows chama o app, que baixa
// e entrega os bytes). O que entra na pasta sobe; "Liberar espaço" é do Explorer.
//
//   nuvem → disco ... `sincronizar()`: árvore inteira na primeira vez (e ao abrir o
//                     app, se a última tiver mais de 3 dias), depois só as mudanças
//                     (`fp/mudancas`, âncora no servidor); o que falhar é relistado
//                     pasta por pasta, nunca a árvore inteira de novo
//   disco → nuvem ... `localMudou()` (observador de pasta) e as respostas a
//                     `aoApagar` / `aoRenomear` (o Windows PERGUNTA antes de apagar
//                     ou renomear um placeholder — dá para recusar)
//   abrir ........... `baixar()`: download conferido pela impressão
//
// ⚠️ O que mexe no disco passa pela interface [NativoNuvem]: no Windows é a Cloud
// Files API (C++ no runner); nos testes, um simulador. Assim a regra inteira é
// testada sem Windows.
// ⚠️ A IDENTIDADE de cada placeholder é "<id>" (pastas) ou "<id>:<versão>"
// (arquivos): é por ela que se sabe de qual versão uma edição local partiu — a
// base do conflito.
// ⚠️ Nada aqui lê o CONTEÚDO de um placeholder que pode não estar no disco: ler
// faria o Windows pedir o download ao próprio app (o nativo recusa esse caso).
// Só se lê arquivo que não é placeholder ou que foi editado (fora de "em dia").
// ⚠️⚠️ O que um caminho É (pasta? da nuvem?) pergunta-se ao [NativoNuvem.estado],
// NUNCA ao `FileSystemEntity.typeSync(followLinks: false)`: no Windows ele responde
// `link` para tudo que é da nuvem, e a 1.3.2 não entrava em pasta nenhuma por isso
// (ver disco.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'api.dart';
import 'disco.dart';
import 'ignorados.dart';
import 'impressao.dart';
import 'nomes.dart';
import 'transferencia.dart';

/// Um item do domínio (`/v1/cloud/fp/*`).
class ItemFp {
  final String id;
  final String? pai;
  final String nome;
  final bool pasta;
  final int tamanho;
  final String? impressao;
  final int versao;
  final int criadoMs, modificadoMs;

  const ItemFp(this.id, this.pai, this.nome, this.pasta,
      {this.tamanho = 0, this.impressao, this.versao = 0, this.criadoMs = 0, this.modificadoMs = 0});

  factory ItemFp.deJson(Map j) => ItemFp(
        '${j['id']}',
        j['pai'] as String?,
        '${j['nome']}',
        j['tipo'] == 'pasta',
        tamanho: (j['tamanho'] as num?)?.toInt() ?? 0,
        impressao: j['impressao'] as String?,
        versao: (j['versao'] as num?)?.toInt() ?? 0,
        criadoMs: (j['criado_ms'] as num?)?.toInt() ?? 0,
        modificadoMs: (j['modificado_ms'] as num?)?.toInt() ?? 0,
      );

  String get identidade => pasta ? id : '$id:$versao';
}

String idDaIdentidade(String? identidade) => identidade == null ? '' : identidade.split(':').first;

int? versaoDaIdentidade(String? identidade) {
  final i = identidade?.indexOf(':') ?? -1;
  return i < 0 ? null : int.tryParse(identidade!.substring(i + 1));
}

int? numeroDoItem(String id) => id.startsWith('i') ? int.tryParse(id.substring(1)) : null;

/// Como o sistema vê um caminho do disco.
class EstadoLocal {
  final bool placeholder;   // é um arquivo/pasta da nuvem (tem identidade)
  final bool emDia;         // igual à nuvem (não foi editado aqui)
  final bool pasta;
  final bool hidratado;     // o conteúdo está no disco
  final String? identidade;
  const EstadoLocal({this.placeholder = false, this.emDia = false, this.pasta = false, this.hidratado = true, this.identidade});
}

class NovoPlaceholder {
  final String nome, identidade;
  final bool pasta;
  final int tamanho, criadoMs, modificadoMs;
  const NovoPlaceholder(this.nome, this.identidade, this.pasta, this.tamanho, this.criadoMs, this.modificadoMs);
}

/// Um caminho do disco que NÃO está "placeholder em dia" (ver [NativoNuvem.varrer]).
class EntradaLocal {
  final String caminho;
  final bool pasta, placeholder, emDia;
  const EntradaLocal(this.caminho, {this.pasta = false, this.placeholder = false, this.emDia = false});
}

/// O que o sistema operacional faz por nós (Cloud Files API no Windows).
abstract class NativoNuvem {
  /// Percorre a árvore inteira abaixo de [raiz] e devolve só o que está FORA de
  /// "placeholder em dia": arquivo/pasta comum (nunca subiu), arquivo editado e
  /// pasta da nuvem que perdeu a marca de "em dia" porque algo mudou dentro.
  Future<List<EntradaLocal>> varrer(String raiz);

  /// Marca uma pasta da nuvem (ou a raiz) como "em dia" de novo.
  Future<bool> marcarEmDia(String caminho);

  /// Cria placeholders (só nuvem, em dia) dentro de [pasta]. Nome que já existe é ignorado.
  Future<void> criarPlaceholders(String pasta, List<NovoPlaceholder> itens);

  /// null = o caminho não existe.
  Future<EstadoLocal?> estado(String caminho);

  /// Troca a identidade/metadados de um placeholder e o marca em dia. [desidratar]:
  /// tira o conteúdo do disco (a versão da nuvem mudou ou "liberar depois de enviar").
  Future<bool> atualizar(String caminho, String identidade,
      {int? tamanho, int? criadoMs, int? modificadoMs, bool desidratar = false});

  /// Transforma um arquivo/pasta comum (que acabou de subir) em placeholder em dia.
  Future<bool> converter(String caminho, String identidade, {bool desidratar = false});

  Future<bool> desidratar(String caminho);

  /// Renomear/mover/apagar no disco a pedido da NUVEM (o nativo não pergunta à nuvem
  /// de volta quando quem mexe é o próprio app).
  Future<void> mover(String de, String para);
  Future<void> apagar(String caminho);
}

/// Algo a mostrar na tela do app (histórico/problemas).
class EventoSobDemanda {
  final String tipo;        // enviado | baixado | conflito | removido | problema
  final String caminho;
  final String? detalhe;
  const EventoSobDemanda(this.tipo, this.caminho, [this.detalhe]);
  @override
  String toString() => '$tipo $caminho${detalhe == null ? '' : ' ($detalhe)'}';
}

class ProvedorSobDemanda {
  final Api api;
  final NativoNuvem nativo;
  final String raiz;
  final File arquivoEstado;
  final Ignorados ignorados;
  final String computador;
  bool liberarAposEnviar;
  final void Function(EventoSobDemanda e)? aoEvento;

  /// Tempo que um arquivo precisa ficar parado antes de subir (ainda pode estar sendo gravado).
  Duration esperaGravacao;

  String? ancora;
  /// id do domínio → caminho relativo ('/' como separador; '' = a raiz).
  final Map<String, String> indice = {};

  /// Falta uma volta completa. ⚠️ Só sai de `true` quando ela termina INTEIRA: caiu a
  /// rede no meio (ou o servidor pediu para esperar), a próxima tenta de novo.
  bool _completoPendente = false;

  /// Versão do arquivo de estado. O gravado pela 1.3.2 (sem formato) só conhece as
  /// pastas de cima: quem vem dele faz UMA volta completa ao atualizar.
  static const int _formato = 2;

  /// Durante a volta completa: os ids que existem na nuvem (o resto sai do índice no fim).
  Set<String>? _vistos;

  /// Durante a volta: os filhos de cada pasta, vindos de uma vez ([_lerArvore]).
  Map<String, List<ItemFp>>? _arvore;
  DateTime? _semArvoreAte;
  int? _meuDrive;
  Future<void> _fila = Future.value();
  final Set<String> _sujos = {};
  Timer? _timerSujos;
  /// O que deu problema DEFINITIVO ao subir (sem permissão, fora de Meu Drive…):
  /// caminho → como ele estava. A conferência do disco não tenta de novo enquanto
  /// ele não mudar — senão o mesmo aviso voltaria a cada ciclo.
  final Map<String, String> _recusados = {};

  /// Já está na nuvem, mas o Windows não deixou ligar o arquivo daqui ao item (aberto
  /// em outro programa…): caminho → identidade e como ele estava. A conferência do
  /// disco tenta ligar de novo SEM enviar outra vez — enviar a cada ciclo criava uma
  /// "(conflito de …)" por vez.
  final Map<String, ({String identidade, String assinatura})> _aLigar = {};

  /// O jeito do Office (e de outros programas) de salvar: renomeia o original para um
  /// nome temporário, põe o arquivo novo no lugar e apaga o temporário. Para a nuvem
  /// isso é UMA versão nova do mesmo arquivo: caminho original → o que ele era.
  /// ⚠️ Sem isto, cada "Salvar" criava um item novo e mandava o antigo para a lixeira
  /// — perdia o compartilhamento e gerava conflito nos outros computadores.
  final Map<String, ({String identidade, String temporario, DateTime quando})> _trocas = {};

  /// O que está com problema AGORA (caminho → o motivo). Some sozinho quando se resolve.
  final Map<String, String> _problemas = {};
  Map<String, String> get problemas => Map.unmodifiable(_problemas);

  /// ⚠️ Um item ruim (arquivo aberto em outro programa, fixado, nome que o Windows
  /// recusa…) NÃO para a volta: antes, uma falha no Meu Drive abortava tudo,
  /// "Compartilhados comigo" e "Drives compartilhados" nunca eram preenchidos e a volta
  /// recomeçava a cada ciclo (caso real, nov/2026). Com falhas, a âncora vale assim mesmo.
  ///
  /// As PASTAS (id → caminho) em que algo falhou. A revisão relista SÓ elas, sem
  /// descer pelas subpastas que já estão no disco. ⚠️ Até a 1.3.1 a revisão era uma
  /// VOLTA COMPLETA a cada 10 min: quem enxerga drives grandes listava milhares de
  /// pastas por causa de um arquivo aberto no Excel — com vários computadores assim,
  /// eram ~40 listagens por segundo e o servidor ficou em 96% de CPU (21/12/2026).
  final Map<String, String> _refazer = {};

  /// Uma falha que não deu para prender a uma pasta (o pai não está no índice): a
  /// revisão seguinte é uma volta completa — com o mesmo intervalo crescente.
  bool _revisaoCompleta = false;
  bool _relistar = false;   // ver [_relistarJa]
  DateTime? _proximaRevisao;
  int _rodadasComFalha = 0;

  /// Espera da 1ª revisão; com a falha se repetindo, dobra até [intervaloMaximo].
  Duration intervaloRevolta = const Duration(minutes: 10);
  Duration intervaloMaximo = const Duration(hours: 1);

  /// Quando a última volta completa terminou. Ao abrir o app, só refaz a árvore
  /// inteira se ela tiver mais que [validadeCompleto] (senão, só as mudanças).
  DateTime? completoEm;
  /// ⚠️ É só uma rede: as mudanças vêm pela âncora e o que falha é relistado à parte.
  Duration validadeCompleto = const Duration(days: 3);

  bool get completoVencido =>
      ancora == null || completoEm == null || _completoPendente || DateTime.now().difference(completoEm!) > validadeCompleto;

  /// Para os testes e o registro: quando é a próxima revisão (null = nenhuma).
  DateTime? get proximaRevisao => _proximaRevisao;

  /// Para os testes e o registro: as pastas que a próxima revisão relista.
  Map<String, String> get pastasARevisar => Map.unmodifiable(_refazer);

  ProvedorSobDemanda({
    required this.api,
    required this.nativo,
    required this.raiz,
    required this.arquivoEstado,
    required this.computador,
    Ignorados? ignorados,
    this.liberarAposEnviar = false,
    this.aoEvento,
    this.esperaGravacao = const Duration(seconds: 2),
  }) : ignorados = ignorados ?? Ignorados();

  // ===================================================================
  // Estado (âncora + índice)
  // ===================================================================

  void carregar() {
    try {
      final j = jsonDecode(arquivoEstado.readAsStringSync()) as Map<String, dynamic>;
      ancora = j['ancora'] as String?;
      indice
        ..clear()
        ..addAll(((j['indice'] as Map?) ?? {}).map((k, v) => MapEntry('$k', '$v')));
      completoEm = DateTime.tryParse('${j['completo_em'] ?? ''}');
      _completoPendente = j['formato'] != _formato;
      _trocas
        ..clear()
        ..addAll(((j['trocas'] as Map?) ?? {}).map((k, v) => MapEntry(
            '$k', (identidade: '${(v as List)[0]}', temporario: '${v[1]}', quando: DateTime.fromMillisecondsSinceEpoch(0)))));
      _aLigar
        ..clear()
        ..addAll(((j['a_ligar'] as Map?) ?? {}).map((k, v) =>
            MapEntry('$k', (identidade: '${(v as List)[0]}', assinatura: '${v[1]}'))));
      _refazer
        ..clear()
        ..addAll(((j['refazer'] as Map?) ?? {}).map((k, v) => MapEntry('$k', '$v')));
      // Falhas de antes de fechar o app: revisadas no primeiro ciclo.
      _proximaRevisao = _refazer.isEmpty ? null : DateTime.now();
    } catch (_) {
      ancora = null;
      indice.clear();
      completoEm = null;
      _refazer.clear();
      _trocas.clear();
      _aLigar.clear();
    }
  }

  /// O índice mudou por algo daqui (envio, renomeação) e ainda não foi para o disco.
  /// ⚠️ Sem gravar, fechar o app perdia o item recém-enviado: apagado na nuvem depois,
  /// ele ficava neste computador para sempre (ninguém sabia que caminho era aquele id).
  bool _porSalvar = false;
  Timer? _timerSalvar;

  /// Grava daqui a um instante: mover mil arquivos pergunta mil vezes, e cada gravação
  /// escreve o índice inteiro.
  void _salvarLogo() {
    if (!_porSalvar) return;
    if (esperaGravacao == Duration.zero) return _salvar();
    _timerSalvar ??= Timer(esperaGravacao, _salvar);
  }

  void _salvar() {
    _timerSalvar?.cancel();
    _timerSalvar = null;
    _porSalvar = false;
    try {
      arquivoEstado.parent.createSync(recursive: true);
      final tmp = File('${arquivoEstado.path}.tmp');
      tmp.writeAsStringSync(jsonEncode({
        'formato': _completoPendente ? 0 : _formato,
        'ancora': ancora,
        'indice': indice,
        'completo_em': completoEm?.toIso8601String(),
        'refazer': _refazer,
        'trocas': {for (final e in _trocas.entries) e.key: [e.value.identidade, e.value.temporario]},
        'a_ligar': {for (final e in _aLigar.entries) e.key: [e.value.identidade, e.value.assinatura]},
      }));
      tmp.renameSync(arquivoEstado.path);
    } catch (_) {}
  }

  /// Esquece tudo (desligar): a próxima vez começa pela árvore inteira.
  void esquecer() {
    ancora = null;
    indice.clear();
    completoEm = null;
    _refazer.clear();
    _revisaoCompleta = false;
    _completoPendente = false;
    _proximaRevisao = null;
    _recusados.clear();
    _aLigar.clear();
    _trocas.clear();
    _problemas.clear();
    try {
      if (arquivoEstado.existsSync()) arquivoEstado.deleteSync();
    } catch (_) {}
  }

  // ===================================================================
  // Fila: uma coisa de cada vez (árvore, mudanças, envios)
  // ===================================================================

  Future<T> _serial<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _fila = _fila.then((_) async {
      try {
        c.complete(await f());
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    return c.future;
  }

  // ===================================================================
  // Caminhos
  // ===================================================================

  String _abs(String rel) => rel.isEmpty ? raiz : p.join(raiz, rel.split('/').join(p.separator));

  /// null = fora da raiz.
  String? relDe(String abs) {
    final n = p.normalize(abs);
    if (p.equals(n, raiz)) return '';
    if (!p.isWithin(raiz, n)) return null;
    return p.relative(n, from: raiz).split(p.separator).join('/');
  }

  static String _junta(String rel, String nome) => rel.isEmpty ? nome : '$rel/$nome';
  static String _paiDe(String rel) => rel.contains('/') ? rel.substring(0, rel.lastIndexOf('/')) : '';
  static String _nomeDe(String rel) => rel.contains('/') ? rel.substring(rel.lastIndexOf('/') + 1) : rel;

  void _ev(String tipo, String caminho, [String? detalhe]) {
    if (tipo == 'problema') {
      _problemas[caminho] = detalhe ?? '';
    } else {
      _problemas.remove(caminho);
    }
    aoEvento?.call(EventoSobDemanda(tipo, caminho, detalhe));
  }

  void _indexar(String id, String rel) {
    if (indice[id] != rel) _porSalvar = true;
    indice[id] = rel;
    _vistos?.add(id);
  }

  void _moverIndice(String de, String para) {
    final novos = <String, String>{};
    indice.forEach((id, rel) {
      if (rel == de) {
        novos[id] = para;
      } else if (rel.startsWith('$de/')) {
        novos[id] = para + rel.substring(de.length);
      }
    });
    indice.addAll(novos);
    _porSalvar = true;
  }

  void _tirarDoIndice(String rel) => indice.removeWhere((_, r) => r == rel || r.startsWith('$rel/'));

  // ===================================================================
  // Destino de uma escrita
  // ===================================================================

  Future<int> _meuDriveId() async {
    if (_meuDrive != null) return _meuDrive!;
    final eu = await api.eu();
    return _meuDrive = ((eu['meu_drive'] as Map)['id'] as num).toInt();
  }

  /// O destino (para `envios` e `pastas`) de quem é criado dentro do contêiner [id].
  Future<Map<String, dynamic>?> _destino(String id) async {
    if (id == 'meu') return {'espaco_id': await _meuDriveId()};
    if (id.startsWith('e')) {
      final n = int.tryParse(id.substring(1));
      return n == null ? null : {'espaco_id': n};
    }
    final n = numeroDoItem(id);
    return n == null ? null : {'pasta_id': n};
  }

  /// O contêiner (id do domínio) da pasta relativa [rel]. null = não é da nuvem (ainda).
  Future<String?> _idDaPasta(String rel) async {
    if (rel.isEmpty) return 'raiz';
    final est = await nativo.estado(_abs(rel));
    if (est == null || !est.pasta) return null;
    // Pasta que já está na nuvem e o Windows não deixou ligar ainda: vale a da nuvem.
    return est.placeholder ? idDaIdentidade(est.identidade) : _aLigar[rel]?.identidade;
  }

  // ===================================================================
  // nuvem → disco
  // ===================================================================

  /// Põe o disco igual à nuvem: a árvore inteira na primeira vez, depois só as mudanças.
  ///
  /// ⚠️ A volta completa só acontece na primeira vez, com a âncora vencida, quando a
  /// anterior não terminou ([_completoPendente]) ou quando quem chama pede. O que falhou
  /// é revisado pasta por pasta ([_revisar]).
  Future<void> sincronizar({bool completo = false}) => _serial(() async {
        try {
          await _sincronizar(completo);
        } finally {
          // Caiu a rede no meio: o que já foi posto no disco precisa estar no índice.
          if (_porSalvar) _salvar();
        }
      });

  Future<void> _sincronizar(bool completo) async {
    if (completo) _completoPendente = true;
    if (ancora == null || _completoPendente) {
      try {
        await _completo();
        return;
      } on ApiErro catch (e) {
        // O servidor pediu para esperar a vez (ele limita as voltas completas):
        // enquanto isso as mudanças continuam chegando.
        if (e.status != 429 || ancora == null) rethrow;
      }
    }
    await _mudancas();
    final r = _proximaRevisao;
    if (r != null && !DateTime.now().isBefore(r)) await _revisar();
  }

  /// Revisa agora o que falhou, sem esperar a data marcada (testes e "tentar de novo").
  Future<void> revisarAgora() => _serial(_revisar);

  Future<void> _completo() async {
    _completoPendente = true;
    final a = await api.fpAncora();   // ANTES de percorrer: o que mudar durante a volta vem depois
    _revisaoCompleta = false;
    _refazer.clear();
    // ⚠️ O índice NÃO é esvaziado: interrompida no meio, a volta deixaria só as pastas
    // de cima nele. O que a nuvem não tem mais sai no fim, com a volta inteira feita.
    _vistos = {};
    _indexar('raiz', '');
    try {
      await _popular('raiz', '');
      indice.removeWhere((id, _) => !_vistos!.contains(id));
    } finally {
      _vistos = null;
      _arvore = null;
    }
    _completoPendente = false;
    // Vale MESMO com itens que falharam (senão nada mais chegaria): as pastas deles
    // são relistadas sozinhas na revisão ([_agendarRevisao]).
    ancora = a;
    completoEm = DateTime.now();
    _agendarRevisao();
    _salvar();
  }

  /// Relista só as pastas em que algo falhou — sem descer pelas subpastas que já
  /// estão no disco (as que faltavam descem inteiras). Falhou de novo: a próxima
  /// revisão espera o dobro, até [intervaloMaximo].
  Future<void> _revisar() async {
    if (_revisaoCompleta) {
      await _completo();
      return;
    }
    // Pais antes dos filhos: a pasta de cima pode criar a de baixo.
    final lista = _refazer.entries.toList()..sort((a, b) => a.value.length.compareTo(b.value.length));
    _refazer.clear();
    for (var i = 0; i < lista.length; i++) {
      final id = lista[i].key;
      // A pasta pode ter mudado de lugar (as mudanças acertam o índice) ou sumido.
      final rel = id == 'raiz' ? '' : indice[id];
      if (rel == null) continue;
      try {
        await _isolado(rel, () => _popular(id, rel, recursivo: false), id, rel);
      } catch (_) {
        // Sem rede: o que não foi revisado volta para a lista e tenta no próximo ciclo.
        for (final e in lista.skip(i)) {
          _refazer.putIfAbsent(e.key, () => e.value);
        }
        _salvar();
        rethrow;
      }
    }
    _agendarRevisao();
    _salvar();
  }

  void _agendarRevisao() {
    if (_relistar && _refazer.isNotEmpty) {
      _relistar = false;
      _proximaRevisao = DateTime.now();
      return;
    }
    if (_refazer.isEmpty && !_revisaoCompleta) {
      _proximaRevisao = null;
      _rodadasComFalha = 0;
      return;
    }
    var espera = intervaloRevolta * (1 << (_rodadasComFalha > 10 ? 10 : _rodadasComFalha));
    if (espera > intervaloMaximo) espera = intervaloMaximo;
    _rodadasComFalha++;
    _proximaRevisao = DateTime.now().add(espera);
  }

  /// Esta pasta precisa ser relistada já no próximo ciclo (não é falha: algo mudou de
  /// nome aqui e o lugar antigo é de outro item da nuvem).
  void _relistarJa(String id, String rel) {
    _refazer[id] = rel;
    _porSalvar = true;
    _relistar = true;
    _proximaRevisao = DateTime.now();
  }

  /// Sem rede, servidor fora ou computador desconectado: isso interrompe a volta (a
  /// próxima tenta tudo). Qualquer outro erro é do ITEM e a volta segue.
  static bool _interrompe(Object e) => e is ApiErro && (e.transitorio || e.desconectado);

  /// [pastaId]/[pastaRel]: a pasta que a revisão relista para tentar de novo. Sem
  /// ela, vale a pasta de cima do caminho (se estiver no índice); sem nenhuma, a
  /// revisão seguinte é uma volta completa.
  void _falhou(String rel, Object e, [String? pastaId, String? pastaRel]) {
    if (pastaId != null && pastaRel != null) {
      _refazer[pastaId] = pastaRel;
    } else {
      final pai = _paiDe(rel);
      final id = _idDoCaminho(pai);
      if (id != null) {
        _refazer[id] = pai;
      } else {
        _revisaoCompleta = true;
      }
    }
    _ev('problema', rel, 'não foi possível pôr no computador: ${_motivo(e)}');
  }

  static String _motivo(Object e) => switch (e) {
        ApiErro() => e.mensagem,
        FileSystemException() => e.osError?.message.trim() ?? e.message,
        _ => '$e',
      };

  /// O id da pasta da nuvem neste caminho ('' = a raiz). null = não está no índice.
  String? _idDoCaminho(String rel) {
    if (rel.isEmpty) return 'raiz';
    for (final e in indice.entries) {
      if (e.value == rel && e.key != 'raiz') return e.key;
    }
    return null;
  }

  /// Um item (ou uma subpasta inteira): o erro dele vira problema e a volta continua.
  Future<void> _isolado(String rel, Future<void> Function() f, [String? pastaId, String? pastaRel]) async {
    try {
      await f();
    } catch (e) {
      if (_interrompe(e)) rethrow;
      _falhou(rel, e, pastaId, pastaRel);
    }
  }

  /// Placeholders em lote; se o lote falha, um a um — o ruim vira problema, os outros aparecem.
  Future<void> _criar(String rel, List<NovoPlaceholder> novos, String pastaId) async {
    try {
      await nativo.criarPlaceholders(_abs(rel), novos);
    } catch (e) {
      if (_interrompe(e)) rethrow;
      for (final n in novos) {
        await _isolado(_junta(rel, n.nome), () => nativo.criarPlaceholders(_abs(rel), [n]), pastaId, rel);
      }
    }
  }

  /// Tudo o que há abaixo de [id], agrupado pela pasta — a árvore de um drive inteiro em
  /// poucos pedidos. null = o servidor ainda não tem esta listagem (vai pasta a pasta).
  Future<Map<String, List<ItemFp>>?> _lerArvore(String id) async {
    if (_semArvoreAte != null && DateTime.now().isBefore(_semArvoreAte!)) return null;
    final out = <String, List<ItemFp>>{id: []};
    var depois = 0;
    var mais = true;
    try {
      while (mais) {
        final r = await api.fpArvore(id, depois);
        for (final j in (r['itens'] as List?) ?? const []) {
          final f = ItemFp.deJson(j as Map);
          if (f.pasta) out.putIfAbsent(f.id, () => []);
          out.putIfAbsent(f.pai ?? id, () => []).add(f);
        }
        mais = r['mais'] == true;
        final n = (r['depois_de'] as num?)?.toInt() ?? 0;
        // ⚠️ Resposta que não anda = listagem pela metade. Usá-la tiraria do computador
        // o que faltou nela: vai pasta a pasta.
        if (mais && n <= depois) return null;
        depois = n;
      }
    } on ApiErro catch (e) {
      if (_interrompe(e)) rethrow;
      if (e.status == 404 || e.status == 405) _semArvoreAte = DateTime.now().add(const Duration(hours: 1));
      return null;
    }
    return out;
  }

  /// Os filhos de uma pasta. [agora] = pergunta ao servidor mesmo com a árvore já lida.
  Future<List<ItemFp>> _filhos(String id, {bool agora = false}) async {
    if (!agora) {
      final lidos = _arvore?[id];
      if (lidos != null) return lidos;
    }
    final out = <ItemFp>[];
    int? pos = 0;
    while (pos != null) {
      final r = await api.fpFilhos(id, pos);
      out.addAll(((r['itens'] as List?) ?? const []).map((j) => ItemFp.deJson(j as Map)));
      pos = (r['proximo'] as num?)?.toInt();
    }
    return out;
  }

  NovoPlaceholder _np(ItemFp f) => NovoPlaceholder(f.nome, f.identidade, f.pasta, f.tamanho, f.criadoMs, f.modificadoMs);

  static const _semArvore = {'raiz', 'comigo', 'drives'};

  /// Uma pasta da nuvem e tudo abaixo dela (a população é COMPLETA: o Explorer não pergunta).
  ///
  /// [recursivo] = false (a revisão): acerta só esta pasta e desce apenas pelas
  /// subpastas que ainda não estavam no disco (essas descem inteiras).
  Future<void> _popular(String id, String rel, {bool recursivo = true}) async {
    // Um drive, o Meu Drive ou uma pasta inteira: a listagem vem de uma vez.
    final minha = recursivo && _arvore == null && !_semArvore.contains(id);
    try {
      if (minha) _arvore = await _lerArvore(id);
      await _popularPasta(id, rel, recursivo);
    } catch (e) {
      _interrompida(id, rel);
      rethrow;
    } finally {
      if (minha) _arvore = null;
    }
  }

  /// Caiu a rede com esta pasta já no disco e ainda não preenchida: ela é relistada no
  /// próximo ciclo. ⚠️ Sem isso ficava vazia (ou pela metade) — as mudanças que vêm depois
  /// só dizem que a PASTA mudou, e ela já estava no lugar. (Na volta completa não
  /// precisa: a volta inteira se repete.)
  void _interrompida(String id, String rel) {
    if (_vistos != null) return;
    _refazer[id] = rel;
    _proximaRevisao = DateTime.now();
    _porSalvar = true;
  }

  Future<void> _popularPasta(String id, String rel, bool recursivo) async {
    final filhos = await _filhos(id);
    // Os avisos de "não foi possível pôr no computador" desta pasta valem até aqui: o
    // que continuar falhando avisa de novo.
    _problemas.removeWhere((k, _) => k.isNotEmpty && (k == rel || _paiDe(k) == rel) && !_recusados.containsKey(k));
    // O que só mudou de nome ou de pasta vai para o lugar novo, sem baixar de novo. O que
    // está aberto em outro programa fica onde está até a próxima vez — criar outro no
    // lugar novo deixaria o mesmo arquivo em dois lugares.
    final presos = <String>{};
    for (final f in filhos) {
      final velho = indice[f.id];
      final fr = _junta(rel, f.nome);
      if (velho == null || velho.isEmpty || velho == fr) continue;
      var foi = false;
      await _isolado(fr, () async {
        await _mudarDeLugar(f.id, velho, fr);
        foi = true;
      }, id, rel);
      if (!foi) {
        presos.add(f.id);
        _vistos?.add(f.id);
      }
    }
    final chaves = {for (final f in filhos) chaveNome(f.nome)};
    final novos = <NovoPlaceholder>[];
    final aEnviar = <String>[];
    final pastasNovas = <String>{};
    for (final f in filhos) {
      if (presos.contains(f.id)) continue;
      final fr = _junta(rel, f.nome);
      await _isolado(fr, () async {
        final est = await nativo.estado(_abs(fr));
        if (est == null) {
          final t = _trocas[fr];
          if (t != null && idDaIdentidade(t.identidade) == f.id && DateTime.now().difference(t.quando) < const Duration(minutes: 1)) {
            // Um programa está salvando AGORA: ocupar o nome faria o "Salvar" falhar.
            _refazer[id] = rel;
            return;
          }
          _trocas.remove(fr);   // o programa não pôs nada no lugar: o da nuvem volta
          novos.add(_np(f));
          if (f.pasta) pastasNovas.add(f.id);
        } else if (est.placeholder && idDaIdentidade(est.identidade) == f.id) {
          if (!f.pasta) await _conferirArquivo(fr, f, est);
        } else if (!est.placeholder && idDaIdentidade(_trocas[fr]?.identidade) == f.id) {
          aEnviar.add(fr);   // o arquivo que um programa acabou de salvar no lugar deste
        } else if (est.pasta && f.pasta) {
          // Pasta com o nome de uma pasta da nuvem (comum, ou de uma que foi recriada
          // lá): viram a mesma, e o conteúdo se acerta abaixo.
          await _ligar(fr, f.identidade);
          pastasNovas.add(f.id);
        } else if (est.placeholder) {
          // Placeholder de OUTRO item com este nome (apagado e recriado na nuvem).
          if ((est.emDia || est.pasta) && await _apagarLocal(fr)) {
            novos.add(_np(f));
            if (f.pasta) pastasNovas.add(f.id);
          } else {
            // Foi editado aqui: sobe primeiro; o da nuvem entra na próxima vez.
            aEnviar.add(fr);
            _refazer[id] = rel;
          }
        } else if (!est.pasta && !f.pasta && await _mesmoConteudo(fr, f)) {
          // O mesmo arquivo dos dois lados: liga, sem copiar nem guardar duas vezes.
          if (!await _ligar(fr, f.identidade)) throw const _EmUso();
        } else {
          // Arquivo deste computador com o nome de um item da nuvem: o local vira a cópia de conflito.
          final livre = _nomeLivre(rel, nomeConflito(f.nome, computador, DateTime.now()));
          await nativo.mover(_abs(fr), _abs(_junta(rel, livre)));
          aEnviar.add(_junta(rel, livre));
          novos.add(_np(f));
          if (f.pasta) pastasNovas.add(f.id);
          _ev('conflito', _junta(rel, livre), 'a versão deste computador foi guardada com outro nome');
        }
      }, id, rel);
      await _sobrou(f.id, fr);
      _indexar(f.id, fr);   // depois: apagar o que ocupava o lugar tira do índice o que estiver neste caminho
    }
    if (novos.isNotEmpty) await _criar(rel, novos, id);
    // O que está no disco e a nuvem não tem.
    var locais = const <String>[];
    try {
      locais = nomesDentro(_abs(rel));
    } catch (e) {
      _falhou(rel, e, id, rel);
    }
    for (final nome in locais) {
      if (ignorados.nome(nome) || chaves.contains(chaveNome(nome))) continue;
      final er = _junta(rel, nome);
      await _isolado(er, () async {
        final est = await nativo.estado(_abs(er));
        if (est == null) return;
        if (est.placeholder && (est.emDia || est.pasta)) {
          // Saiu da nuvem. Pasta: some o que está em dia; o que foi editado aqui fica.
          if (await _apagarLocal(er)) {
            _ev('removido', er);
          } else {
            _refazer[id] = rel;   // aberto em outro programa: confere de novo depois
          }
        } else {
          aEnviar.add(er);
        }
      }, id, rel);
    }
    for (final r in aEnviar) {
      await _isolado(r, () => _enviarLocal(r), id, rel);
    }
    // Cada subpasta à parte: um problema no Meu Drive não deixa "Compartilhados comigo"
    // e "Drives compartilhados" vazios. A que falhar inteira é relistada na revisão.
    final descer = [for (final f in filhos) if (f.pasta && (recursivo || pastasNovas.contains(f.id))) f];
    for (var i = 0; i < descer.length; i++) {
      final f = descer[i];
      final fr = indice[f.id];
      if (fr == null) continue;
      // Não deu para criar a pasta: a de cima é relistada na revisão, que a cria e a
      // preenche — descer agora só produziria falhas repetidas. ⚠️ Pergunta-se ao
      // NATIVO: para o Dart, no Windows, a pasta da nuvem é um link (ver disco.dart).
      if ((await nativo.estado(_abs(fr)))?.pasta != true) {
        _refazer.putIfAbsent(id, () => rel);
        continue;
      }
      try {
        await _isolado(fr, () => _popular(f.id, fr), f.id, fr);
      } catch (_) {
        for (final g in descer.skip(i + 1)) {
          final gr = indice[g.id];
          if (gr != null) _interrompida(g.id, gr);
        }
        rethrow;
      }
    }
  }

  /// O item já está no disco em [velho] (foi renomeado ou movido na nuvem): leva para
  /// [novo]. false = não estava lá, ou o lugar novo está ocupado por outra coisa.
  Future<bool> _mudarDeLugar(String id, String velho, String novo) async {
    final v = await nativo.estado(_abs(velho));
    if (v == null || !v.placeholder || idDaIdentidade(v.identidade) != id) return false;
    final n = await nativo.estado(_abs(novo));
    if (n != null) {
      if (!n.placeholder || idDaIdentidade(n.identidade) != id) return false;
      // Mudou só maiúscula/minúscula: para o Windows é o mesmo caminho.
      if (velho.toLowerCase() != novo.toLowerCase()) {
        if (!await _apagarLocal(velho)) await _sobrou(id, novo);   // já está no lugar novo: o antigo sobrou
        if (v.pasta) _relistarJa(id, novo);   // a que fica é uma sobra de antes: pode não ter tudo
        return true;
      }
    }
    try {
      await nativo.mover(_abs(velho), _abs(novo));
    } catch (_) {
      // Aberto em outro programa. A pasta de ANTES também é relistada depois: se a de
      // destino for apagada nesse meio-tempo, é só nela que se descobre que ele saiu.
      final antes = _idDoCaminho(_paiDe(velho));
      if (antes != null) _refazer[antes] = _paiDe(velho);
      rethrow;
    }
    if (v.emDia) await nativo.marcarEmDia(_abs(novo));   // mudar de nome tira a marca
    _moverIndice(velho, novo);
    return true;
  }

  /// O arquivo comum em [rel] tem o mesmo conteúdo do item da nuvem?
  Future<bool> _mesmoConteudo(String rel, ItemFp f) async {
    if (f.impressao == null) return false;
    try {
      final a = File(_abs(rel));
      if (a.lengthSync() != f.tamanho) return false;
      return (await Impressao.deArquivo(a))?.hex == f.impressao;
    } on FileSystemException {
      return false;
    }
  }

  /// Liga o que está em [rel] ao item da nuvem, em dia. false = o Windows não deixou
  /// agora: a conferência do disco tenta de novo ([_aLigar]).
  Future<bool> _ligar(String rel, String identidade, {int? tamanho, bool desidratar = false}) async {
    final est = await nativo.estado(_abs(rel));
    if (est == null) return false;
    final ok = est.placeholder
        ? await nativo.atualizar(_abs(rel), identidade, tamanho: est.pasta ? null : tamanho, desidratar: desidratar)
        : await nativo.converter(_abs(rel), identidade, desidratar: desidratar);
    if (ok) {
      _aLigar.remove(rel);
      _problemas.remove(rel);
    } else {
      _aLigar[rel] = (identidade: identidade, assinatura: _assinatura(rel));
      _porSalvar = true;
    }
    return ok;
  }

  /// Muda o nome no disco. false = está aberto em outro programa, ou já existe alguma
  /// coisa com o nome novo (fica como está).
  ///
  /// ⚠️⚠️ NUNCA por cima: renomear no Windows (e no Mac) SUBSTITUI o que estiver no
  /// destino, sem avisar. O nome vem do servidor, que não sabe o que há neste disco —
  /// um arquivo editado aqui e ainda não enviado sumiria.
  Future<bool> _mover(String de, String para) async {
    if (de.toLowerCase() != para.toLowerCase() && await nativo.estado(_abs(para)) != null) return false;
    try {
      await nativo.mover(_abs(de), _abs(para));
      return true;
    } on FileSystemException {
      return false;
    }
  }

  String _nomeLivre(String rel, String nome) {
    var n = nome, i = 2;
    while (FileSystemEntity.typeSync(_abs(_junta(rel, n)), followLinks: false) != FileSystemEntityType.notFound) {
      n = nomeComSufixo(nome, i++);
    }
    return n;
  }

  /// Um arquivo que existe dos dois lados: a nuvem mudou?
  Future<void> _conferirArquivo(String rel, ItemFp f, EstadoLocal est) async {
    final v = versaoDaIdentidade(est.identidade);
    if (v == f.versao) {
      if (!est.emDia) await _enviarLocal(rel);   // editado aqui com o app fechado
      return;
    }
    // A listagem é de antes de este computador enviar uma versão: a daqui é a mais nova.
    if (v != null && v > f.versao && est.emDia) return;
    if (est.emDia) {
      // Versão nova na nuvem: o conteúdo antigo sai do disco (desce de novo quando abrirem).
      // ⚠️ O Windows recusa com o arquivo aberto e isso volta como `false`, não como erro.
      if (!await nativo.atualizar(_abs(rel), f.identidade,
          tamanho: f.tamanho, criadoMs: f.criadoMs, modificadoMs: f.modificadoMs, desidratar: true)) {
        throw const _EmUso();
      }
    } else {
      // Os dois lados mudaram: a versão daqui sobe com a base antiga e o servidor
      // guarda como cópia de conflito.
      await _enviarLocal(rel);
    }
  }

  Future<void> _mudancas() async {
    var mais = true;
    while (mais) {
      final m = await api.fpMudancas(ancora!);
      if (m['estado'] != 'ok') {
        await _completo();
        return;
      }
      final itens = ((m['itens'] as List?) ?? const []).map((j) => ItemFp.deJson(j as Map)).toList();
      final removidos = ((m['removidos'] as List?) ?? const []).map((e) => '$e').toList();
      var pendentes = await _aplicarTodos(itens);
      for (final id in removidos) {
        final rel = indice[id];
        if (rel == null || rel.isEmpty) continue;
        await _isolado(rel, () async {
          // O nome pode já ser de outro item (o arquivo foi recriado na nuvem).
          final est = await nativo.estado(_abs(rel));
          if (est != null && est.placeholder && idDaIdentidade(est.identidade) != id) return;
          if (await _apagarLocal(rel)) {
            if (est != null) _ev('removido', rel);
          } else {
            // Aberto em outro programa, ou editado aqui: a pasta é conferida de novo depois.
            final pai = _paiDe(rel), idPai = await _idDaPasta(pai);
            if (idPai != null) _refazer[idPai] = pai;
          }
          _tirarDoIndice(rel);
        });
        indice.remove(id);
      }
      // O que esperava alguém sair do lugar.
      if (pendentes.isNotEmpty) pendentes = await _aplicarTodos(pendentes);
      await _relistarPastasDe(pendentes);
      final nova = m['ancora'] as String? ?? ancora;
      final mudou = nova != ancora || itens.isNotEmpty || removidos.isNotEmpty || _porSalvar;
      ancora = nova;
      mais = m['mais'] == true;
      if (mudou) _salvar();   // sem novidade não regrava o arquivo (o índice inteiro) a cada ciclo
    }
    if (_proximaRevisao == null && (_refazer.isNotEmpty || _revisaoCompleta)) {
      _agendarRevisao();
      _salvar();
    }
  }

  /// Aplica os itens que mudaram. Devolve os que não deram AGORA: a pasta de cima não
  /// existe mais (ou não é visível), ou o lugar está ocupado por outra coisa.
  ///
  /// ⚠️ Pasta desconhecida NÃO é motivo de volta completa: pergunta-se ao servidor só
  /// pelas pastas de cima que faltam ([_acharPasta]). Até a 1.3.2 uma mudança numa pasta
  /// fora do índice fazia o computador percorrer tudo — a cada mudança de um drive.
  Future<List<ItemFp>> _aplicarTodos(List<ItemFp> itens) async {
    var pendentes = itens;
    final semVer = <String>{};
    for (var volta = 0; volta < 8 && pendentes.isNotEmpty; volta++) {
      final prox = <ItemFp>[];
      for (final it in pendentes) {
        try {
          if (!await _aplicar(it)) prox.add(it);
        } catch (e) {
          // Um item que não dá para aplicar não trava a fila: a âncora anda e a
          // pasta dele é relistada na revisão (pai fora do índice: volta completa).
          if (_interrompe(e)) rethrow;
          final paiRel = it.pai == null ? null : (it.pai == 'raiz' ? '' : indice[it.pai]);
          if (paiRel == null) _revisaoCompleta = true;
          _falhou(paiRel == null ? it.nome : _junta(paiRel, it.nome), e, paiRel == null ? 'raiz' : it.pai, paiRel ?? '');
        }
      }
      if (prox.length == pendentes.length) {
        var achou = false;
        final faltam = {
          for (final it in prox)
            if (it.pai != null && !indice.containsKey(it.pai) && !semVer.contains(it.pai)) it.pai!,
        };
        for (final pai in faltam) {
          if (await _acharPasta(pai)) {
            achou = true;
          } else {
            semVer.add(pai);
          }
        }
        if (!achou) return prox;
      }
      pendentes = prox;
    }
    return pendentes;
  }

  /// Põe no índice (e no disco) a pasta [id] e as de cima dela que ainda não estão lá.
  /// false = ela não existe mais ou esta pessoa não a vê.
  Future<bool> _acharPasta(String id) async {
    final falta = <ItemFp>[];
    var atual = id;
    while (atual != 'raiz' && !indice.containsKey(atual)) {
      if (falta.length >= 64) return false;
      final ItemFp it;
      try {
        it = ItemFp.deJson(await api.fpItem(atual));
      } on ApiErro catch (e) {
        if (_interrompe(e)) rethrow;
        return false;
      }
      if (it.pai == null || !it.pasta) return false;
      falta.add(it);
      atual = it.pai!;
    }
    for (final it in falta.reversed) {
      var ok = false;
      await _isolado(it.nome, () async => ok = await _aplicar(it), it.pai, it.pai == 'raiz' ? '' : indice[it.pai]);
      if (!ok) {
        await _relistarPastasDe([it]);
        if (!indice.containsKey(it.id)) return false;
      }
    }
    return true;
  }

  /// O lugar destes itens está ocupado por outra coisa aqui: relista só as pastas deles
  /// (a de agora e a de antes), que é onde a diferença se resolve.
  Future<void> _relistarPastasDe(List<ItemFp> itens) async {
    final pastas = <String>{};
    for (final it in itens) {
      // A pasta nova pode não existir mais (nada a pôr no disco), mas da antiga ele saiu.
      if (it.pai != null && indice[it.pai] != null) pastas.add(it.pai!);
      final velho = indice[it.id];
      final idVelho = velho == null || velho.isEmpty ? null : _idDoCaminho(_paiDe(velho));
      if (idVelho != null) pastas.add(idVelho);
    }
    for (final id in pastas) {
      // ⚠️ O caminho é o de AGORA: acertar uma pasta pode ter mudado a outra de lugar, e
      // relistar pelo caminho antigo poria os arquivos dela dentro de outra.
      final rel = indice[id];
      if (rel == null) continue;
      await _isolado(rel, () => _popular(id, rel, recursivo: false), id, rel);
    }
  }

  /// false = a pasta de cima não está no índice, ou o lugar está ocupado por outra coisa.
  Future<bool> _aplicar(ItemFp it) async {
    if (it.id == 'raiz') return true;
    final paiRel = it.pai == null ? null : (it.pai == 'raiz' ? '' : indice[it.pai]);
    if (paiRel == null) return false;
    final novoRel = _junta(paiRel, it.nome);
    final velho = indice[it.id];
    if (velho != null && velho.isNotEmpty && velho != novoRel) await _mudarDeLugar(it.id, velho, novoRel);
    final est = await nativo.estado(_abs(novoRel));
    if (est == null) {
      final t = _trocas[novoRel];
      if (t != null && idDaIdentidade(t.identidade) == it.id && DateTime.now().difference(t.quando) < const Duration(minutes: 1)) {
        return true;   // um programa está salvando agora neste nome
      }
      await nativo.criarPlaceholders(_abs(paiRel), [_np(it)]);
      if (await nativo.estado(_abs(novoRel)) == null) throw const FileSystemException('o Windows não criou o item');
      _indexar(it.id, novoRel);
      if (it.pasta) await _popular(it.id, novoRel);   // pasta nova (ou recém-compartilhada): o conteúdo também
      return true;
    }
    if (est.placeholder && idDaIdentidade(est.identidade) == it.id) {
      _indexar(it.id, novoRel);
      if (!it.pasta) await _conferirArquivo(novoRel, it, est);
      return true;
    }
    return false;
  }

  /// Apaga do disco o que está em dia com a nuvem. O que foi editado aqui (ou
  /// nunca subiu) FICA. true = sumiu tudo.
  Future<bool> _apagarLocal(String rel) async {
    final abs = _abs(rel);
    final est = await nativo.estado(abs);
    if (est == null) return true;
    if (est.pasta) {
      var tudo = true;
      for (final nome in nomesDentro(abs)) {
        tudo = await _apagarLocal(_junta(rel, nome)) && tudo;
      }
      if (tudo) {
        try {
          await nativo.apagar(abs);
        } catch (_) {
          tudo = false;
        }
      }
      if (tudo) _tirarDoIndice(rel);
      return tudo;
    }
    if ((est.placeholder && est.emDia) || ignorados.nome(_nomeDe(rel))) {
      try {
        await nativo.apagar(abs);
        _tirarDoIndice(rel);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  // ===================================================================
  // disco → nuvem
  // ===================================================================

  /// O observador de pasta viu mudanças nestes caminhos. Junta por um instante e envia.
  void localMudou(Iterable<String> caminhos) {
    for (final c in caminhos) {
      final rel = relDe(c);
      if (rel == null || rel.isEmpty || ignorados.caminho(rel)) continue;
      _sujos.add(rel);
      if (_recusados.remove(rel) != null) _problemas.remove(rel);
    }
    _agendar();
  }

  void _agendar() {
    if (_sujos.isEmpty) return;
    _timerSujos?.cancel();
    _timerSujos = Timer(esperaGravacao, () => processarLocais());
  }

  /// Ficou algo para enviar (sem rede, arquivo aberto em outro programa)? O app
  /// chama [processarLocais] de novo a cada ciclo.
  bool get temPendentes => _sujos.isNotEmpty;

  /// Envia o que está pendente (normalmente chamado pelo temporizador do observador).
  Future<void> processarLocais() => _serial(_processar);

  Future<void> _processar() async {
    final lista = _sujos.toList()..sort((a, b) => a.length.compareTo(b.length));
    _sujos.clear();
    final feitos = <String>{};
    for (final rel in lista) {
      if (feitos.any((f) => rel.startsWith('$f/'))) continue;   // a pasta acima já levou
      final r = await _enviarLocal(rel);
      if (r != null) feitos.add(r);
    }
    if (_porSalvar) _salvar();
  }

  /// Confere o DISCO inteiro: o que não é placeholder em dia vai para a fila de
  /// envio, e a pasta da nuvem que só perdeu a marca de "em dia" (o Windows a tira
  /// quando algo muda dentro) a recebe de volta quando tudo abaixo dela está em dia.
  ///
  /// ⚠️ É a rede do observador de pasta: o `watcher` do Dart só avisa de ARQUIVO —
  /// pasta nova (vazia) não gera aviso nenhum e ficaria no disco para sempre — e um
  /// observador que cai não avisa ninguém. Roda a cada ciclo do app.
  /// Devolve quantos itens estavam pendentes (0 = tudo em dia).
  Future<int> conferirDisco() => _serial(() async {
        // O que foi recusado e já mudou (ou saiu daqui) deixa de ser problema.
        _recusados.removeWhere((rel, como) {
          if (como.isNotEmpty && _assinatura(rel) == como) return false;
          _problemas.remove(rel);
          return true;
        });
        final lista = await nativo.varrer(raiz);
        var pendentes = 0;
        var pastasFora = false;
        for (final e in lista) {
          final rel = relDe(e.caminho);
          if (rel == null || rel.isEmpty || ignorados.caminho(rel)) continue;
          if (e.placeholder && e.pasta) {
            pastasFora = true;
            continue;
          }
          // ⚠️ Vale para o que está DENTRO de uma pasta recusada: cada arquivo dela
          // faria a pasta ser tentada de novo, a cada ciclo (medido: duas pastas
          // assim eram milhares de pedidos por dia).
          if (_recusadoOuDentro(rel)) continue;
          if (!_aLigar.containsKey(rel)) pendentes++;
          _sujos.add(rel);
        }
        if (_sujos.isNotEmpty) await _processar();
        if (pendentes > 0 || pastasFora) await _marcarPastasEmDia();
        return pendentes;
      });

  bool _recusadoOuDentro(String rel) {
    for (var r = rel; r.isNotEmpty; r = _paiDe(r)) {
      if (_recusados.containsKey(r)) return true;
    }
    return false;
  }

  /// As pastas da nuvem fora de "em dia" sem nada pendente abaixo delas voltam a
  /// "em dia" (e a raiz, quando não sobra nada). Sem isso o Explorer mostraria o
  /// ícone de "sincronizando" na pasta para sempre, mesmo com tudo enviado.
  Future<void> _marcarPastasEmDia() async {
    final lista = await nativo.varrer(raiz);
    final pastas = <String>[];
    final resto = <String>[];
    for (final e in lista) {
      final rel = relDe(e.caminho);
      if (rel == null || rel.isEmpty || ignorados.caminho(rel)) continue;
      (e.placeholder && e.pasta ? pastas : resto).add(rel);
    }
    for (final d in pastas) {
      if (resto.any((r) => r.startsWith('$d/'))) continue;
      await nativo.marcarEmDia(_abs(d));
    }
    if (resto.isEmpty) await nativo.marcarEmDia(raiz);
  }

  String _assinatura(String rel) {
    try {
      final st = FileStat.statSync(_abs(rel));
      if (st.type == FileSystemEntityType.notFound) return '';
      return '${st.type}|${st.size}|${st.modified.millisecondsSinceEpoch}';
    } catch (_) {
      return '';
    }
  }

  /// Um problema que não se resolve sozinho: aparece na tela e não é tentado de
  /// novo enquanto o arquivo/pasta não mudar.
  void _problema(String rel, String msg) {
    _recusados[rel] = _assinatura(rel);
    _ev('problema', rel, msg);
  }

  /// Envia o que mudou em [rel] (arquivo novo, pasta nova ou edição). Devolve o
  /// caminho efetivamente tratado (uma pasta-mãe que ainda não subiu leva junto).
  Future<String?> _enviarLocal(String rel) async {
    var est = await nativo.estado(_abs(rel));
    if (est == null || (est.placeholder && est.emDia)) return null;
    // A pasta-mãe ainda não é da nuvem? Ela sobe primeiro, com tudo dentro.
    var alvo = rel;
    var pai = _paiDe(rel);
    while (pai.isNotEmpty) {
      final ep = await nativo.estado(_abs(pai));
      if (ep == null) return null;
      if (ep.placeholder || _aLigar.containsKey(pai)) break;
      alvo = pai;
      est = ep;
      pai = _paiDe(pai);
    }
    try {
      if (est!.pasta) {
        if (!est.placeholder) await _criarPastaNaNuvem(alvo);
      } else {
        await _enviarArquivo(alvo, est);
      }
    } on ApiErro catch (e) {
      if (e.transitorio) {
        _sujos.add(alvo);   // sem rede: tenta no próximo ciclo
      } else {
        _problema(alvo, e.status == 403 ? 'Sem permissão para guardar aqui.' : e.mensagem);
      }
    } on FileSystemException {
      _sujos.add(alvo);     // aberto/travado por outro programa: tenta depois
    }
    return alvo;
  }

  Future<void> _criarPastaNaNuvem(String rel) async {
    // Já está na nuvem; só falta o Windows deixar ligar.
    final ja = _aLigar[rel];
    if (ja != null) {
      await _ligar(rel, ja.identidade);
      return;
    }
    final idPai = await _idDaPasta(_paiDe(rel));
    final destino = idPai == null ? null : await _destino(idPai);
    if (destino == null) {
      _problema(rel, 'Aqui só dá para guardar dentro de Meu Drive, de um drive ou de uma pasta.');
      return;
    }
    final Map<String, dynamic> r;
    try {
      r = await api.criarPasta(
          espacoId: (destino['espaco_id'] as num?)?.toInt(), pastaId: (destino['pasta_id'] as num?)?.toInt(), nome: _nomeDe(rel));
    } on ApiErro catch (e) {
      if (e.status != 409 && e.status != 404) rethrow;
      if (await _recriarPasta(_paiDe(rel))) return _criarPastaNaNuvem(rel);
      if (e.status == 404) rethrow;
      // Já existe uma pasta com este nome na nuvem: as duas viram a mesma. (Recusar
      // deixava a pasta — e tudo dentro dela — sem subir para sempre.)
      final chave = chaveNome(_nomeDe(rel));
      final igual = (await _filhos(idPai!, agora: true)).where((f) => f.pasta && chaveNome(f.nome) == chave).firstOrNull;
      if (igual == null) rethrow;   // é um ARQUIVO com este nome
      await _juntarPasta(rel, igual);
      return;
    }
    final pasta = (r['pasta'] as Map).cast<String, dynamic>();
    final id = 'i${pasta['id']}';
    final fim = await _nomeDaNuvem(rel, '${pasta['nome']}', idPai!);
    final eraDaNuvem = (await nativo.estado(_abs(fim)))?.placeholder == true;
    await _ligar(fim, id);
    _indexar(id, fim);
    // E tudo o que já está dentro dela.
    for (final nome in nomesDentro(_abs(fim))) {
      if (ignorados.nome(nome)) continue;
      await _enviarLocal(_junta(fim, nome));
    }
    // Recriada: o que era da pasta antiga e está em dia sai (foi para a lixeira com ela).
    if (eraDaNuvem) _relistarJa(id, fim);
  }

  /// A pasta [rel] foi para a lixeira na nuvem com algo daqui ainda por subir: o que foi
  /// editado vence a exclusão, e ela volta. false = não é esse o caso.
  Future<bool> _recriarPasta(String rel) async {
    if (rel.isEmpty) return false;
    final id = await _idDaPasta(rel);
    if (id == null || numeroDoItem(id) == null) return false;   // Meu Drive e drives não se recriam
    try {
      await api.fpItem(id);
      return false;
    } on ApiErro catch (e) {
      if (e.status != 404) rethrow;
    }
    _aLigar.remove(rel);
    await _criarPastaNaNuvem(rel);
    return await _idDaPasta(rel) != id;
  }

  /// Uma pasta deste computador com o nome de uma que já está na nuvem.
  Future<void> _juntarPasta(String rel, ItemFp f) async {
    var fim = rel;
    if (f.nome != _nomeDe(rel)) {
      final novo = _junta(_paiDe(rel), f.nome);
      if (await _mover(rel, novo)) fim = novo;
    }
    await _sobrou(f.id, fim);
    await _ligar(fim, f.id);
    _indexar(f.id, fim);
    await _popular(f.id, fim);
  }

  /// O item [id] da nuvem passa a ser o de [novo] sem ter sido MOVIDO para lá (o lugar
  /// estava ocupado). Se o do lugar antigo ainda está no disco, relistar a pasta dele o
  /// tira — senão o mesmo item ficaria em dois lugares.
  Future<void> _sobrou(String id, String novo) async {
    final velho = indice[id];
    if (velho == null || velho.isEmpty || velho.toLowerCase() == novo.toLowerCase()) return;
    final est = await nativo.estado(_abs(velho));
    if (est == null || !est.placeholder || idDaIdentidade(est.identidade) != id) return;
    final pai = _paiDe(velho), idPai = _idDoCaminho(pai);
    if (idPai != null) _relistarJa(idPai, pai);
  }

  /// O servidor guardou com outro nome: muda aqui também. Aberto em outro programa,
  /// fica com o nome daqui até a pasta ser relistada.
  Future<String> _nomeDaNuvem(String rel, String nome, String idPai) async {
    if (nome == _nomeDe(rel)) return rel;
    final novo = _junta(_paiDe(rel), nome);
    final mudou = await _mover(rel, novo);
    _relistarJa(idPai, _paiDe(rel));
    return mudou ? novo : rel;
  }

  Future<void> _enviarArquivo(String rel, EstadoLocal est) async {
    // Só na nuvem, fora de "em dia" (mudou de nome, de atributo…): não há conteúdo
    // para enviar, e ler pediria o download a este mesmo aplicativo.
    if (est.placeholder && !est.hidratado) {
      await nativo.marcarEmDia(_abs(rel));
      return;
    }
    var identidade = est.placeholder ? est.identidade : _trocas[rel]?.identidade;
    final ja = _aLigar[rel];
    if (ja != null) {
      if (ja.assinatura.isNotEmpty && ja.assinatura == _assinatura(rel)) {
        // Já subiu: só falta ligar. Ligou, a pasta é relistada — o nome daqui pode ser de
        // outro item da nuvem (o deste ficou como cópia de conflito).
        if (await _ligar(rel, ja.identidade, desidratar: liberarAposEnviar)) {
          final idPai = await _idDaPasta(_paiDe(rel));
          if (idPai != null) _relistarJa(idPai, _paiDe(rel));
        }
        return;
      }
      identidade = ja.identidade;   // mudou de novo depois de subir: é versão nova DAQUELE item
      _aLigar.remove(rel);
    }
    final f = File(_abs(rel));
    final st1 = f.statSync();
    if (DateTime.now().difference(st1.modified) < esperaGravacao) {
      _sujos.add(rel);   // ainda pode estar sendo gravado
      _agendar();
      return;
    }
    final imp = await Impressao.deArquivo(f);
    final st2 = f.statSync();
    if (imp == null || st2.size != st1.size || st2.modified != st1.modified) {
      _sujos.add(rel);
      return;
    }
    final n = numeroDoItem(idDaIdentidade(identidade));
    final base = versaoDaIdentidade(identidade);
    if (n != null && base != null) {
      await _enviarVersao(rel, f, imp, st2, n, base);
    } else {
      await _enviarNovo(rel, f, imp, st2);
    }
  }

  Future<void> _enviarNovo(String rel, File f, Impressao imp, FileStat st) async {
    final idPai = await _idDaPasta(_paiDe(rel));
    final destino = idPai == null ? null : await _destino(idPai);
    if (destino == null) {
      _problema(rel, 'Aqui só dá para guardar dentro de Meu Drive, de um drive ou de uma pasta.');
      return;
    }
    final EnvioConcluido? r;
    try {
      r = await enviarConteudo(api, f, imp, st, {'nome': _nomeDe(rel), ...destino});
    } on ApiErro catch (e) {
      // A pasta de cima sumiu da nuvem: ela volta, e leva este arquivo junto.
      if ((e.status == 404 || e.status == 409) && await _recriarPasta(_paiDe(rel))) return;
      rethrow;
    }
    if (r == null) {
      _sujos.add(rel);
      return;
    }
    _trocas.remove(rel);
    final item = ItemFp('i${r.item['id']}', null, '${r.item['nome']}', false, versao: (r.item['versao'] as num?)?.toInt() ?? 1);
    final fim = await _nomeDaNuvem(rel, item.nome, idPai!);
    // ⚠️ Liga MESMO sem ter conseguido mudar o nome: sem isso o arquivo voltava à fila
    // e cada ciclo criava outra cópia "(conflito de …)" na nuvem.
    await _ligar(fim, item.identidade, tamanho: imp.tamanho, desidratar: liberarAposEnviar);
    _indexar(item.id, fim);
    if (r.conflito) {
      _ev('conflito', fim, 'já havia outro arquivo com este nome na nuvem; o daqui foi guardado como ${item.nome}');
    } else {
      _ev('enviado', fim);
    }
  }

  Future<void> _enviarVersao(String rel, File f, Impressao imp, FileStat st, int n, int base) async {
    EnvioConcluido? r;
    try {
      r = await enviarConteudo(api, f, imp, st, {'nome': _nomeDe(rel), 'item_id': n, 'base_versao': base});
    } on ApiErro catch (e) {
      if (e.status != 404) rethrow;
      // Apagado na nuvem enquanto era editado aqui: sobe como arquivo novo.
      await _enviarNovo(rel, f, imp, st);
      return;
    }
    if (r == null) {
      _sujos.add(rel);
      return;
    }
    _trocas.remove(rel);
    final v = (r.item['versao'] as num?)?.toInt() ?? base + 1;
    if (!r.conflito) {
      await _ligar(rel, 'i$n:$v', tamanho: imp.tamanho, desidratar: liberarAposEnviar);
      final antes = indice['i$n'];
      _indexar('i$n', rel);
      _ev('enviado', rel);
      // Enquanto era editado aqui, ele mudou de nome ou de pasta na nuvem.
      if (antes != null && antes != rel) await _acertarLugar(n, rel);
      return;
    }
    // A nuvem mudou antes: o que subiu virou a CÓPIA DE CONFLITO. O arquivo daqui
    // passa a ser a cópia, e o original volta como placeholder (só nuvem).
    final copia = 'i${r.item['id']}';
    final copiaRel = _junta(_paiDe(rel), '${r.item['nome']}');
    final mudou = await _mover(rel, copiaRel);
    final fim = mudou ? copiaRel : rel;
    await _ligar(fim, '$copia:$v', tamanho: imp.tamanho, desidratar: liberarAposEnviar);
    _indexar(copia, fim);
    if (mudou) {
      await _acertarLugar(n, rel);
    } else {
      final idPai = await _idDaPasta(_paiDe(rel));
      if (idPai != null) _relistarJa(idPai, _paiDe(rel));   // aberto em outro programa: os nomes se acertam quando fechar
    }
    _ev('conflito', copiaRel, 'a nuvem tinha uma versão mais nova; a sua foi guardada com este nome');
  }

  /// Põe o item [n] onde ele está AGORA na nuvem (pode ter mudado de pasta ou de nome).
  /// Não deu (sem rede, lugar ocupado, aberto): a pasta de [rel] é relistada em seguida.
  Future<void> _acertarLugar(int n, String rel) async {
    try {
      if (await _aplicar(ItemFp.deJson(await api.fpItem('i$n')))) return;
    } on ApiErro catch (e) {
      if (e.status == 404) return;   // apagado na nuvem: a remoção chega pelas mudanças
    } catch (_) {}
    final idPai = await _idDaPasta(_paiDe(rel));
    if (idPai != null) _relistarJa(idPai, _paiDe(rel));
  }

  // ===================================================================
  // O Windows pergunta (o usuário apagou / renomeou um placeholder)
  // ===================================================================

  /// Nome que um programa usa enquanto salva: "1A2B3C4D.tmp", "~WRL0001.tmp", "1A2B3C4D".
  bool _temporario(String nome) => ignorados.nome(nome) || _hexa.hasMatch(nome);
  static final RegExp _hexa = RegExp(r'^(?=.*[A-F])[0-9A-F]{8}$');

  /// O caminho original de quem está, agora, com o nome temporário [rel].
  String? _originalDe(String? rel) {
    if (rel == null) return null;
    for (final e in _trocas.entries) {
      if (e.value.temporario == rel) return e.key;
    }
    return null;
  }

  /// true = pode apagar (foi para a lixeira do NN Cloud).
  Future<bool> aoApagar(String identidade, String caminho) async {
    final n = numeroDoItem(idDaIdentidade(identidade));
    if (n == null) return false;   // pastas fixas e drives não se apagam
    // Um programa terminou de salvar e joga fora a versão anterior: para a nuvem, o
    // arquivo continua lá (o novo sobe como versão dele; se nada vier, ele volta).
    if (_originalDe(relDe(caminho)) != null) return true;
    if (_temporario(p.basename(caminho))) {
      // Sobra de um "Salvar" interrompido: na nuvem este item tem outro nome, e é o
      // arquivo de verdade. Apagar a sobra não pode levá-lo para a lixeira.
      try {
        if ((await api.fpItem('i$n'))['nome'] != p.basename(caminho)) return true;
      } on ApiErro catch (e) {
        if (e.status != 404) return false;
      }
    }
    try {
      // A recusa vem ITEM A ITEM (`ok: false`) numa resposta 200 — não só como erro HTTP.
      final r = await api.lixeira([n], confirmado: true);
      final it = r.isEmpty ? null : r.first;
      if (it != null && it['ok'] != true) {
        throw ApiErro((it['codigo'] as num?)?.toInt() ?? 422, '${it['erro'] ?? 'O item não foi para a lixeira.'}');
      }
    } on ApiErro catch (e) {
      if (e.status != 404) {
        _ev('problema', relDe(caminho) ?? caminho, e.status == 403 ? 'Sem permissão para apagar.' : e.mensagem);
        return false;
      }
    }
    // Só o que estava NESTE caminho: se o item também está em outro lugar (mudou de pasta
    // na nuvem agora há pouco), é a remoção que vem de lá que tira o outro.
    final rel = relDe(caminho);
    if (rel != null) _tirarDoIndice(rel);
    _porSalvar = true;
    _salvarLogo();
    _ev('removido', rel ?? caminho);
    return true;
  }

  /// true = pode renomear/mover. Para fora da pasta (ex.: Lixeira do Windows) = apagar.
  Future<bool> aoRenomear(String identidade, String de, String para) async {
    final relPara = relDe(para);
    if (relPara == null) return aoApagar(identidade, de);
    final relDeC = relDe(de);
    final n = numeroDoItem(idDaIdentidade(identidade));
    if (n == null || relDeC == null || relPara.isEmpty) return false;
    // Para a nuvem, quem está com nome temporário continua com o nome de antes.
    final original = _originalDe(relDeC);
    if (original != null) {
      _trocas.remove(original);
      if (original == relPara) return true;   // o programa desistiu: tudo como estava
    }
    final atual = original ?? relDeC;
    if (versaoDaIdentidade(identidade) != null && _temporario(_nomeDe(relPara)) && !_temporario(_nomeDe(atual))) {
      _trocas[atual] = (identidade: identidade, temporario: relPara, quando: DateTime.now());
      // Se nada aparecer no lugar dele, relistar a pasta devolve o arquivo da nuvem.
      final idPai = await _idDaPasta(_paiDe(atual));
      if (idPai != null) {
        _refazer[idPai] = _paiDe(atual);
        _proximaRevisao ??= DateTime.now().add(intervaloRevolta);
      }
      _porSalvar = true;
      _salvarLogo();
      return true;
    }
    try {
      final paiNovo = _paiDe(relPara), paiVelho = _paiDe(atual);
      if (paiNovo != paiVelho) {
        final idPai = await _idDaPasta(paiNovo);
        final destino = idPai == null ? null : await _destino(idPai);
        if (destino == null) return false;
        await api.mover(n, espacoId: (destino['espaco_id'] as num?)?.toInt(), pastaId: (destino['pasta_id'] as num?)?.toInt());
      }
      if (_nomeDe(relPara) != _nomeDe(atual)) await api.renomear(n, _nomeDe(relPara));
    } on ApiErro catch (e) {
      _ev('problema', relDeC, e.status == 403 ? 'Sem permissão para mover ou renomear.' : e.mensagem);
      return false;
    }
    _moverIndice(atual, relPara);
    _indexar('i$n', relPara);
    _salvarLogo();
    return true;
  }

  // ===================================================================
  // Abrir: o Windows pede o conteúdo
  // ===================================================================

  /// Baixa o conteúdo de [identidade] para [destino] (conferido pela impressão).
  /// [aoReceber] recebe o total já gravado. Lança [ApiErro] se não deu.
  Future<int> baixar(String identidade, File destino, {void Function(int gravados)? aoReceber}) async {
    final n = numeroDoItem(idDaIdentidade(identidade));
    if (n == null) throw const ApiErro(404, 'Item não encontrado.');
    final imp = await baixarConteudo(api, n, destino, aoReceber: aoReceber);
    return imp.tamanho;
  }

  void encerrar() {
    _timerSujos?.cancel();
    _timerSujos = null;
    if (_porSalvar) _salvar();
  }
}

/// O arquivo está aberto em outro programa e o Windows não deixou mexer nele.
class _EmUso implements Exception {
  const _EmUso();
  @override
  String toString() => 'o arquivo está aberto em outro programa; entra quando ele for fechado';
}
