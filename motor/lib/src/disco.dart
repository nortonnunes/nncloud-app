// Ler e mexer no disco do jeito que funciona TAMBÉM no Windows, onde cada arquivo e
// pasta da nuvem é um "ponto de nova análise" (reparse point) da Cloud Files API.
//
// ⚠️⚠️ No Windows, o `dart:io` com `followLinks: false` trata TODO ponto de nova
// análise como `link` — nunca como pasta nem arquivo. Conferido no código do SDK
// (runtime/bin/file_win.cc e directory_win.cc, versões 3.10 a 3.14). Daí:
//   · `FileSystemEntity.typeSync(p, followLinks: false)` devolve `link` para uma pasta
//     da nuvem. A 1.3.2 comparava com `directory`, nunca entrava em pasta nenhuma, e
//     nada do que mudava na nuvem chegava aos computadores Windows (dez/2026). Para
//     saber o que um caminho é, pergunte ao `NativoNuvem.estado`;
//   · `Directory.listSync` devolve também "." e ".." quando a própria pasta é da nuvem
//     (o teste de ponto de nova análise vem antes do que pula os dois);
//   · `File.renameSync` recusa um arquivo da nuvem ("arquivo não encontrado"): o tipo
//     dele é link. `Link.renameSync` funciona. Apagar funciona pelos dois.
// Nada disso aparece no Mac nem no Linux: ali a pasta da nuvem é uma pasta comum.
import 'dart:io';

import 'package:path/path.dart' as p;

/// Os nomes de uma listagem, sem "." e "..".
List<String> semPontos(Iterable<String> nomes) => [
      for (final n in nomes)
        if (n != '.' && n != '..' && n.isNotEmpty) n,
    ];

/// Os nomes que estão dentro de [pasta] (vazio se ela não existe). Lança se o sistema
/// recusar a leitura.
List<String> nomesDentro(String pasta) {
  final d = Directory(pasta);
  if (!d.existsSync()) return const [];
  return semPontos(d.listSync(followLinks: false).map((e) => p.basename(e.path)));
}

/// Renomeia/move arquivo ou pasta, da nuvem ou comum.
void moverNoDisco(String de, String para) {
  if (FileSystemEntity.isDirectorySync(de)) {
    Directory(de).renameSync(para);
  } else if (FileSystemEntity.typeSync(de, followLinks: false) == FileSystemEntityType.link) {
    Link(de).renameSync(para);
  } else {
    File(de).renameSync(para);
  }
}

/// Apaga um arquivo ou uma pasta VAZIA, da nuvem ou comum.
void apagarNoDisco(String caminho) {
  if (FileSystemEntity.isDirectorySync(caminho)) {
    Directory(caminho).deleteSync();
  } else {
    File(caminho).deleteSync();
  }
}
