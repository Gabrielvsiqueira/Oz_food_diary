// Gera as imagens do ícone do Oz (anel verde com o logo "Oz") em
// assets/icon/.
//
//   flutter test tool/app_icon/render_icons_test.dart
//   flutter pub run flutter_launcher_icons
//
// O desenho é feito com o próprio Flutter para as cores e o antisserrilhado
// saírem iguais aos do app. O logo usa a Georgia Itálico do macOS, a mesma
// fonte do OzLogo; por isso o script só roda num Mac. Ver
// docs/arquitetura.md, seção 10 (Ícone).
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oz_contador_de_calorias/configs/theme/app_colors.dart';

const _georgiaItalic = '/System/Library/Fonts/Supplemental/Georgia Italic.ttf';
const _logoFont = 'OzIconLogo';

/// Medidas do desenho em relação ao lado da imagem, no ícone inteiro.
const _ringRadius = 0.30;
const _ringStroke = 0.07;
const _logoSize = 0.30;

/// Diâmetro externo do anel no ícone inteiro (67% do lado).
const _fullExtent = (_ringRadius + _ringStroke / 2) * 2;

/// Primeiro plano do ícone adaptativo do Android: a tela de 108 dp só mostra
/// o círculo central de 72 dp, e a área segura tem 66 dp. O desenho é
/// reduzido para o anel ocupar 46% do lado, dentro da área segura.
const _adaptiveScale = 0.46 / _fullExtent;

/// Três arcos de 30% da volta, com folga de 3,33% entre eles, a partir do
/// topo: lembram os três macros.
const _arcShare = 0.30;
const _slotShare = 1 / 3;

Future<void> _render(
  String path, {
  required int size,
  double scale = 1,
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
  final rect = Rect.fromCircle(
    center: center,
    radius: _ringRadius * scale * side,
  );
  final ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = _ringStroke * scale * side
    ..strokeCap = StrokeCap.butt
    ..isAntiAlias = true
    ..color = monochrome ?? AppColors.primary;
  for (var index = 0; index < 3; index++) {
    canvas.drawArc(
      rect,
      -pi / 2 + index * _slotShare * 2 * pi,
      _arcShare * 2 * pi,
      false,
      ringPaint,
    );
  }
  // Logo igual ao OzLogo: "O" branco e "z" verde.
  final logo = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      style: TextStyle(
        fontFamily: _logoFont,
        fontStyle: FontStyle.italic,
        fontSize: _logoSize * scale * side,
        height: 1,
        color: monochrome ?? Colors.white,
      ),
      children: [
        const TextSpan(text: 'O'),
        TextSpan(
          text: 'z',
          style: TextStyle(color: monochrome ?? AppColors.primary),
        ),
      ],
    ),
  )..layout();
  // Sobe 1% para compensar o espaço da linha abaixo das letras.
  logo.paint(
    canvas,
    center - Offset(logo.width / 2, logo.height / 2 + 0.01 * scale * side),
  );
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(path)..createSync(recursive: true);
  file.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('gera o ícone do Oz', (tester) async {
    await tester.runAsync(() async {
      final font = File(_georgiaItalic).readAsBytesSync();
      await (FontLoader(
        _logoFont,
      )..addFont(Future.value(ByteData.sublistView(font)))).load();

      // iOS e base do Android legado: fundo escuro, sem transparência.
      await _render(
        'assets/icon/icon.png',
        size: 1024,
        background: AppColors.background,
      );
      // Android adaptativo: desenho sobre fundo transparente (o fundo é a cor
      // #0C0B09 no pubspec) e a versão monocromática dos ícones temáticos.
      await _render(
        'assets/icon/icon_foreground.png',
        size: 1024,
        scale: _adaptiveScale,
      );
      await _render(
        'assets/icon/icon_monochrome.png',
        size: 1024,
        scale: _adaptiveScale,
        monochrome: Colors.white,
      );
      // Ícone da ficha no Google Play.
      await _render(
        'store/play_icon_512.png',
        size: 512,
        background: AppColors.background,
      );
    });
  });
}
