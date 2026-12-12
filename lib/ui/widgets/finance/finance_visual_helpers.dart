import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../finance/finance_category_catalog.dart';

Uint8List? tryDecodeBase64Image(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    return base64Decode(raw.trim());
  } catch (_) {
    return null;
  }
}

/// Avatar colorido com gradiente, ícone curado ou foto personalizada para uma categoria financeira.
class FinanceCategoryAvatar extends StatelessWidget {
  final FinanceCategoryMeta category;
  final double size;

  const FinanceCategoryAvatar({
    super.key,
    required this.category,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    final imgBytes = tryDecodeBase64Image(category.imageBase64);
    final preset = category.coverPreset;
    final radius = BorderRadius.circular(size * 0.28);

    if (imgBytes != null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: category.color.withValues(alpha: 0.45),
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.memory(
          imgBytes,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackBadge(preset, radius),
        ),
      );
    }

    return _fallbackBadge(preset, radius);
  }

  Widget _fallbackBadge(FinanceCoverPreset preset, BorderRadius radius) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [category.color, preset.endColor],
        ),
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: category.color.withValues(alpha: 0.25),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Center(
        child: Icon(category.iconData, color: Colors.white, size: size * 0.52),
      ),
    );
  }
}

/// Emblema visual para Bancos (Mercado Pago, Nubank, Inter, Itaú...) ou Serviços (Netflix, Starlink, Enel).
class FinanceBrandAvatar extends StatelessWidget {
  final FinanceBrandMeta? brand;
  final Color fallbackColor;
  final IconData fallbackIcon;
  final String? imageBase64;
  final double size;

  const FinanceBrandAvatar({
    super.key,
    this.brand,
    this.fallbackColor = const Color(0xFF1D4ED8),
    this.fallbackIcon = Icons.account_balance_rounded,
    this.imageBase64,
    this.size = 42,
  });

  @override
  Widget build(BuildContext context) {
    final imgBytes = tryDecodeBase64Image(imageBase64);
    final radius = BorderRadius.circular(size * 0.30);

    if (imgBytes != null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(borderRadius: radius),
        clipBehavior: Clip.antiAlias,
        child: Image.memory(
          imgBytes,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _renderBrand(radius),
        ),
      );
    }

    return _renderBrand(radius);
  }

  Widget _renderBrand(BorderRadius radius) {
    final c1 = brand?.primaryColor ?? fallbackColor;
    final c2 =
        brand?.secondaryColor ??
        Color.lerp(fallbackColor, Colors.black, 0.35) ??
        fallbackColor;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c1, c2],
        ),
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: c1.withValues(alpha: 0.28),
            blurRadius: 7,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Center(
        child: brand != null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    brand!.monogram,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: brand!.monogram.length > 2
                          ? size * 0.24
                          : size * 0.31,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              )
            : Icon(fallbackIcon, color: Colors.white, size: size * 0.52),
      ),
    );
  }
}

/// Fundo em gradiente atmosférico com ícone decorativo sutil para cartões de Cofrinho/Conta/Categoria.
class FinanceCoverHeader extends StatelessWidget {
  final FinanceCoverPreset preset;
  final IconData icon;
  final String? imageBase64;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;

  const FinanceCoverHeader({
    super.key,
    required this.preset,
    required this.icon,
    this.imageBase64,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
  });

  @override
  Widget build(BuildContext context) {
    final imgBytes = tryDecodeBase64Image(imageBase64);
    return Container(
      decoration: BoxDecoration(
        gradient: preset.toGradient(),
        borderRadius: borderRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (imgBytes != null)
            Positioned.fill(
              child: Opacity(
                opacity: 0.28,
                child: Image.memory(
                  imgBytes,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          Positioned(
            right: -12,
            bottom: -14,
            child: Icon(
              icon,
              size: 86,
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}
