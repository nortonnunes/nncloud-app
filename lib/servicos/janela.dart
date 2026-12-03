// A janela abre MAXIMIZADA (desde a 1.0.6; até a 1.0.5 era tela cheia, que no
// Windows dava problema: janela branca e a barra de tarefas escondida). Minimizar,
// fechar ou o botão "Minimizar" do topo a tiram da tela e deixam só o ícone ao lado
// do relógio (bandeja / barra de menus); clicar no ícone a traz de volta maximizada.
// Sair do app só pelo menu do ícone.
//
// ⚠️ No macOS a pessoa ainda pode entrar em tela cheia pelo botão verde, e lá a tela
// cheia é um "espaço" próprio: esconder a janela sem sair dela deixaria um espaço
// preto. Por isso o `paraBandeja` sai da tela cheia → espera a animação → esconde.
import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:window_manager/window_manager.dart';

class Janela {
  static bool _indoParaBandeja = false;
  static bool naBandeja = false;
  static bool _porCima = false;

  static bool get indoParaBandeja => _indoParaBandeja;

  /// Mostra a janela maximizada e em primeiro plano (abrir, voltar da bandeja,
  /// comunicado, notificação tocada).
  static Future<void> mostrar() async {
    try {
      await windowManager.setSkipTaskbar(false);
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      if (!await windowManager.isMaximized()) await windowManager.maximize();
      await windowManager.focus();
      naBandeja = false;
    } catch (_) {
      // sem gerenciador de janelas (teste): segue
    }
    _repintar();
  }

  /// Windows: pede quadros novos depois de mostrar e maximizar. A janela muda de
  /// tamanho logo depois de aparecer, e o Flutter descarta o quadro desenhado num
  /// tamanho que já mudou — uma tela parada, como o login, não desenha outro
  /// sozinha, e a janela ficava BRANCA até um clique no ícone da bandeja.
  static void _repintar() {
    if (!Platform.isWindows) return;
    for (final ms in const [150, 500, 1500]) {
      Future<void>.delayed(Duration(milliseconds: ms), () {
        try {
          SchedulerBinding.instance.scheduleForcedFrame();
        } catch (_) {}
      });
    }
  }

  static Future<void> paraBandeja() async {
    if (_indoParaBandeja) return;
    _indoParaBandeja = true;
    try {
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
        // A animação de saída do macOS leva ~0,6 s; escondendo antes, fica o espaço preto.
        await Future<void>.delayed(Duration(milliseconds: Platform.isMacOS ? 750 : 150));
      }
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
      naBandeja = true;
    } catch (_) {
    } finally {
      _indoParaBandeja = false;
    }
  }

  /// Comunicado: a janela volta e fica POR CIMA das outras até o "Entendi".
  static Future<void> chamarAtencao() async {
    await mostrar();
    try {
      if (!_porCima) {
        await windowManager.setAlwaysOnTop(true);
        _porCima = true;
      }
    } catch (_) {}
  }

  static Future<void> soltar() async {
    if (!_porCima) return;
    try {
      await windowManager.setAlwaysOnTop(false);
    } catch (_) {}
    _porCima = false;
  }
}
