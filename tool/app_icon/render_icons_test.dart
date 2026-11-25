// Gera as imagens do ícone do Oz (anel de macros) em assets/icon/.
//
//   flutter test tool/app_icon/render_icons_test.dart
//   dart run flutter_launcher_icons
//
// O desenho é feito com o próprio Flutter para as cores e o antisserrilhado
// saírem iguais aos do app. Ver docs/arquitetura.md, seção 10 (Ícone).
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oz_contador_de_calorias/configs/theme/app_colors.dart';

/// Proporções do anel em relação ao lado da imagem.
class _Ring {
  const _Ring({required this.radius, required this.stroke});

  final double radius;
  final double stroke;

  /// Ícone inteiro (iOS e loja): anel com 63% do lado.
  static const full = _Ring(radius: 0.25, stroke: 0.13);

  /// Primeiro plano do ícone adaptativo do Android: a tela de 108 dp só
  /// mostra o círculo central de 72 dp, e a área segura tem 66 dp. O anel
  /// ocupa 46% do lado, dentro da área segura e com a mesma proporção do
  /// ícone inteiro dentro do círculo visível.
  static const adaptive = _Ring(
    radius: 0.25 * 0.46 / 0.63,
    stroke: 0.13 * 0.46 / 0.63,
  );
}

/// Cada arco ocupa 30% da volta, com 3,33% de folga entre eles, a partir do
/// topo e no sentido horário: carboidrato, proteína e gordura.
const _arcShare = 0.30;
const _slotShare = 1 / 3;

Future<void> _render(
  String path, {
  required int size,
  required _Ring ring,
  Color? background,
  Color? monochrome,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final side = size.toDouble();
  if (background != null) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, side, side),
      Paint()..color = background,
    );
  }
  final center = Offset(side / 2, side / 2);
  final rect = Rect.fromCircle(center: center, radius: ring.radius * side);
  const colors = [AppColors.carbs, AppColors.protein, AppColors.fat];
  for (final (index, color) in colors.indexed) {
    canvas.drawArc(
      rect,
      -pi / 2 + index * _slotShare * 2 * pi,
      _arcShare * 2 * pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ring.stroke * side
        ..strokeCap = StrokeCap.butt
        ..isAntiAlias = true
        ..color = monochrome ?? color,
    );
  }
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(path)..createSync(recursive: true);
  file.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('gera o ícone do Oz', (tester) async {
    await tester.runAsync(() async {
      // iOS e base do Android legado: fundo escuro, sem transparência.
      await _render(
        'assets/icon/icon.png',
        size: 1024,
        ring: _Ring.full,
        background: AppColors.background,
      );
      // Android adaptativo: anel sobre fundo transparente (o fundo é a cor
      // #0C0B09 no pubspec) e a versão monocromática dos ícones temáticos.
      await _render(
        'assets/icon/icon_foreground.png',
        size: 1024,
        ring: _Ring.adaptive,
      );
      await _render(
        'assets/icon/icon_monochrome.png',
        size: 1024,
        ring: _Ring.adaptive,
        monochrome: Colors.white,
      );
      // Ícone da ficha no Google Play.
      await _render(
        'store/play_icon_512.png',
        size: 512,
        ring: _Ring.full,
        background: AppColors.background,
      );
    });
  });
}
