import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Catálogo dos 2 logotipos vetoriais de exemplo embutidos (100% offline, sem assets externos).
class OfficialLogoExample {
  final String id;
  final String title;
  final String description;

  const OfficialLogoExample({
    required this.id,
    required this.title,
    required this.description,
  });

  static const String emblemaCircularId = 'emblema_circular';
  static const String monogramaModernoId = 'monograma_moderno';

  static const List<OfficialLogoExample> all = [
    OfficialLogoExample(
      id: emblemaCircularId,
      title: 'Emblema Institucional Circular',
      description: 'Selo circular concêntrico com estrela geométrica discreta e linhas clássicas.',
    ),
    OfficialLogoExample(
      id: monogramaModernoId,
      title: 'Monograma Arquitetônico Moderno',
      description: 'Escudo quadrado minimalista com arcos e coluna de contraste institucional.',
    ),
  ];

  static OfficialLogoExample? byId(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    for (final e in all) {
      if (e.id == id.trim()) return e;
    }
    return null;
  }

  static Color _hexToColor(String hex, Color fallback) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return fallback;
    final val = int.tryParse(cleaned, radix: 16);
    if (val == null) return fallback;
    return Color(0xFF000000 | val);
  }

  /// Pré-visualização Flutter fiel ao desenho vetorial gerado no PDF.
  static Widget buildPreview({
    required String? logoPngBase64,
    required String? logoExampleId,
    required String primaryColorHex,
    required String accentColorHex,
    double size = 40,
  }) {
    final primary = _hexToColor(primaryColorHex, const Color(0xFF1E3A5F));
    final accent = _hexToColor(accentColorHex, const Color(0xFF2563EB));
    if (logoPngBase64 != null && logoPngBase64.trim().isNotEmpty) {
      try {
        final bytes = base64Decode(logoPngBase64.trim());
        return SizedBox(
          width: size,
          height: size,
          child: Image.memory(bytes, fit: BoxFit.contain),
        );
      } catch (_) {}
    }
    if (logoExampleId == emblemaCircularId ||
        logoExampleId == monogramaModernoId) {
      return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _OfficialLogoPainter(
            exampleId: logoExampleId!,
            primary: primary,
            accent: accent,
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Icon(Icons.image_outlined, size: 18, color: Colors.grey),
      ),
    );
  }
}

class _OfficialLogoPainter extends CustomPainter {
  final String exampleId;
  final Color primary;
  final Color accent;

  const _OfficialLogoPainter({
    required this.exampleId,
    required this.primary,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;
    final r = math.min(w, h) / 2;

    if (exampleId == OfficialLogoExample.emblemaCircularId) {
      canvas.drawCircle(Offset(cx, cy), r * 0.94, Paint()..color = primary);
      canvas.drawCircle(
        Offset(cx, cy),
        r * 0.80,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.08,
      );
      canvas.drawCircle(
        Offset(cx, cy),
        r * 0.68,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.05,
      );
      // Livro aberto / página geométrica + raio superior (emblema universal de instrução)
      final book = Path()
        ..moveTo(cx, cy + r * 0.30)
        ..quadraticBezierTo(
          cx - r * 0.20,
          cy + r * 0.14,
          cx - r * 0.42,
          cy + r * 0.22,
        )
        ..lineTo(cx - r * 0.42, cy - r * 0.12)
        ..quadraticBezierTo(cx - r * 0.18, cy - r * 0.20, cx, cy - r * 0.04)
        ..quadraticBezierTo(
          cx + r * 0.18,
          cy - r * 0.20,
          cx + r * 0.42,
          cy - r * 0.12,
        )
        ..lineTo(cx + r * 0.42, cy + r * 0.22)
        ..quadraticBezierTo(cx + r * 0.20, cy + r * 0.14, cx, cy + r * 0.30)
        ..close();
      canvas.drawPath(book, Paint()..color = Colors.white);
      canvas.drawLine(
        Offset(cx, cy - r * 0.04),
        Offset(cx, cy + r * 0.30),
        Paint()
          ..color = primary
          ..strokeWidth = r * 0.05,
      );
      canvas.drawCircle(
        Offset(cx, cy - r * 0.34),
        r * 0.11,
        Paint()..color = accent,
      );
    } else {
      // Monograma Arquitetônico Moderno
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.04, h * 0.04, w * 0.92, h * 0.92),
        Radius.circular(r * 0.28),
      );
      canvas.drawRRect(rr, Paint()..color = primary);
      // Faixa lateral de destaque
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.14, h * 0.14, w * 0.12, h * 0.72),
          Radius.circular(r * 0.06),
        ),
        Paint()..color = accent,
      );
      // Frontão triangular arquitetônico (salão / local de reunião)
      final roof = Path()
        ..moveTo(w * 0.36, h * 0.42)
        ..lineTo(w * 0.62, h * 0.20)
        ..lineTo(w * 0.88, h * 0.42)
        ..close();
      canvas.drawPath(roof, Paint()..color = Colors.white);
      // Colunas minimalistas
      final colPaint = Paint()..color = Colors.white.withValues(alpha: 0.92);
      canvas.drawRect(
        Rect.fromLTWH(w * 0.41, h * 0.48, w * 0.09, h * 0.28),
        colPaint,
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.57, h * 0.48, w * 0.09, h * 0.28),
        colPaint,
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.73, h * 0.48, w * 0.09, h * 0.28),
        colPaint,
      );
      // Base
      canvas.drawRect(
        Rect.fromLTWH(w * 0.36, h * 0.79, w * 0.52, h * 0.07),
        Paint()..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OfficialLogoPainter old) =>
      old.exampleId != exampleId ||
      old.primary != primary ||
      old.accent != accent;
}
