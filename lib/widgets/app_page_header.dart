import 'package:flutter/material.dart';

/// Shared page header for all main screens.
///
/// Composition: optional 46px gradient icon chip, then a left-aligned
/// column of [title] (headlineLarge) + [subtitle] (bodyMedium, #A6ADBD).
/// Optional [overline] renders above the title (e.g. a greeting), and
/// [titleWidget] can replace the plain title text for branded titles.
class AppPageHeader extends StatelessWidget {
  const AppPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.gradientColors = const [Color(0xFF313969), Color(0xFF232949)],
    this.overline,
    this.titleWidget,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(24, 20, 24, 0),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final List<Color> gradientColors;

  /// Small line of text rendered above the title (e.g. "Good Morning").
  final String? overline;

  /// Replaces the plain title [Text] when provided (e.g. a ShaderMask brand row).
  final Widget? titleWidget;

  /// Optional widget pinned to the right edge of the header row.
  final Widget? trailing;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (overline != null) ...[
          Text(
            overline!,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: const Color(0xFFA6ADBD),
            ),
          ),
          const SizedBox(height: 4),
        ],
        Semantics(
          header: true,
          child:
              titleWidget ?? Text(title, style: theme.textTheme.headlineLarge),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: const Color(0xFFA6ADBD),
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF383F68)),
                gradient: LinearGradient(colors: gradientColors),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
          ],
          Expanded(child: textColumn),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      ),
    );
  }
}
