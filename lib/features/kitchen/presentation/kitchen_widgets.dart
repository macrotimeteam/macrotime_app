import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

/// Kitchen and Grocery Mode use the Dashboard's visual language: white cards
/// with a soft pine outline, a dark pine hero card, sage secondary text and
/// small uppercase eyebrow labels.
abstract final class KitchenStyle {
  static const cardRadius = 20.0;
  static const heroRadius = 24.0;
  static final outline = AppColors.pine.withValues(alpha: .06);
  static final tint = AppColors.pine.withValues(alpha: .06);

  static const eyebrow = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.8,
  );

  static const title = TextStyle(
    fontSize: 28,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -1.1,
    color: AppColors.pine,
  );

  static IconData areaIcon(StorageArea area) => switch (area) {
        StorageArea.pantry => Icons.inventory_2_outlined,
        StorageArea.fridge => Icons.kitchen_outlined,
        StorageArea.freezer => Icons.ac_unit_rounded,
        StorageArea.other => Icons.category_outlined,
      };

  static Color areaColor(StorageArea area) => switch (area) {
        StorageArea.pantry => AppColors.gold,
        StorageArea.fridge => AppColors.sage,
        StorageArea.freezer => const Color(0xFF5B8DB8),
        StorageArea.other => AppColors.charcoal,
      };
}

/// White rounded card matching the Dashboard's summary cards.
class KitchenCard extends StatelessWidget {
  const KitchenCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.dark = false,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool dark;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Material(
        color: dark ? AppColors.pine : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
              dark ? KitchenStyle.heroRadius : KitchenStyle.cardRadius),
          side: BorderSide(color: KitchenStyle.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// Small rounded label used for stock and link status.
class KitchenBadge extends StatelessWidget {
  const KitchenBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
}

/// Empty, error and "nothing found" states, in the Dashboard's state-card
/// style.
class KitchenStateCard extends StatelessWidget {
  const KitchenStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => KitchenCard(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: KitchenStyle.tint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: AppColors.sage, size: 24),
            ),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 8),
            Text(message, style: const TextStyle(color: AppColors.sage)),
            if (action != null) ...[
              const SizedBox(height: 12),
              TextButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      );
}

/// Loading placeholder that keeps the page's shape.
class KitchenLoadingCard extends StatelessWidget {
  const KitchenLoadingCard({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => KitchenCard(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 22),
        child: Column(
          children: [
            CircularProgressIndicator(
              color: AppColors.pine,
              semanticsLabel: label,
            ),
            const SizedBox(height: 16),
            Text(label, style: const TextStyle(color: AppColors.sage)),
          ],
        ),
      );
}
