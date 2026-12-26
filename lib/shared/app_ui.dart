import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/theme.dart';

/// The pieces the screens are built from, the same few the phone app uses
/// (`salepilot_mobile_v2/lib/core/widgets/app_ui.dart`): a row, a search field,
/// a filter, a status word, a figure, an empty state, and a dialog's top and
/// foot. Plain on purpose. Colour means something needs attention, and orange
/// means money.

/// A white surface with one hairline. Holds a figure or a list.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(AppTokens.s5)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: padding, child: child));
}

/// The name of a group of things, in ordinary sentence case.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final label = Text(text, style: Theme.of(context).textTheme.titleSmall);
    if (trailing == null) return label;
    return Row(children: [Expanded(child: label), trailing!]);
  }
}

/// One thing in a list: what it is, a line about it, and its figure.
///
/// No card and no divider. The spacing separates rows; a box around each one
/// only adds lines to look past.
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.value,
    this.below,
    this.trailing,
    this.onTap,
  });

  final String title;

  /// Usually a [Text]; anything that fits on one line.
  final Widget? subtitle;
  final Widget? leading;

  /// The figure on the right: a price, a total.
  final String? value;

  /// Under the figure: a status, a count.
  final Widget? below;

  /// Controls at the far right.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 14)],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
                      ),
                      if (subtitle != null)
                        DefaultTextStyle.merge(
                          style: quiet,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: subtitle!,
                        ),
                    ],
                  ),
                ),
                if (value != null || below != null) ...[
                  const SizedBox(width: 12),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (value != null)
                        Text(
                          value!,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 15,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      if (below != null) DefaultTextStyle.merge(style: quiet, child: below!),
                    ],
                  ),
                ],
                if (trailing != null) ...[const SizedBox(width: 12), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A person at the start of a row: the first letter of their name.
class InitialAvatar extends StatelessWidget {
  const InitialAvatar(this.name, {super.key, this.radius = 20});

  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trimmed = name.trim();
    return CircleAvatar(
      radius: radius,
      backgroundColor: scheme.secondaryContainer,
      child: Text(
        trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase(),
        style: TextStyle(
          color: scheme.onSecondaryContainer,
          fontSize: radius * 0.75,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// The quiet square at the start of a row: a picture, or an icon.
class RowTile extends StatelessWidget {
  const RowTile({super.key, required this.icon, this.imageUrl, this.size = 44});

  final IconData icon;
  final String? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glyph = Icon(icon, size: size * 0.5, color: scheme.onSurfaceVariant);
    final url = imageUrl;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: url == null || url.isEmpty
          ? glyph
          : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => glyph),
    );
  }
}

/// The search field: one round bar, as in Google's apps, with its own clear
/// button so a search is never left on by accident.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.focusNode,
    this.onSubmitted,
    this.onClear,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;

  /// Defaults to emptying the field and reporting it through [onChanged].
  final VoidCallback? onClear;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    OutlineInputBorder edge(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          borderSide: BorderSide(color: color, width: width),
        );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: TextInputAction.search,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15),
        decoration: InputDecoration(
          hintText: hint,
          fillColor: scheme.surfaceContainerLowest,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          enabledBorder: edge(scheme.outlineVariant, 1),
          focusedBorder: edge(scheme.primary, 2),
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 16, right: 10),
            child: Icon(Symbols.search_rounded),
          ),
          prefixIconConstraints: const BoxConstraints(minHeight: 48),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Symbols.close_rounded, size: 20),
                  tooltip: 'Clear',
                  onPressed: onClear ??
                      () {
                        controller.clear();
                        onChanged('');
                      },
                ),
        ),
      ),
    );
  }
}

/// A round, tappable word: a filter, a menu section, a reason.
class AppPill extends StatelessWidget {
  const AppPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color, fill: selected ? 1 : 0),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One choice from a few, side by side, always one of them on. Scrolls
/// sideways rather than wrapping, so it never pushes a list down the page.
class FilterPills<T> extends StatelessWidget {
  const FilterPills({super.key, required this.options, required this.value, required this.onChanged});

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in options.entries)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: AppPill(
                  label: e.value,
                  selected: e.key == value,
                  onTap: () => onChanged(e.key),
                ),
              ),
          ],
        ),
      );
}

/// How something stands, in a word: Paid, Low, Not synced. The semantic colour
/// at 15% behind the same colour, as DESIGN.md has it.
class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, this.color, this.icon});

  final String label;

  /// Null for a plain fact that needs nobody's attention.
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Amber and bright green are unreadable as small text on their own tint,
    // so the word is the same hue taken darker (lighter on a dark screen).
    final base = color;
    final ink = base == null ? scheme.onSurfaceVariant : readable(base, Theme.of(context).brightness);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: base == null ? scheme.surfaceContainer : base.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: ink), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w600, height: 1.33),
            ),
          ),
        ],
      ),
    );
  }

  /// [color] taken far enough from the background to be read as text.
  static Color readable(Color color, Brightness brightness) {
    final hsl = HSLColor.fromColor(color);
    return (brightness == Brightness.dark
            ? hsl.withLightness(hsl.lightness < 0.72 ? 0.72 : hsl.lightness)
            : hsl.withLightness(hsl.lightness > 0.27 ? 0.27 : hsl.lightness))
        .toColor();
  }
}

/// One figure: what it is, how much, and a line about it. Coloured only when
/// it needs somebody to do something.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.sub, this.alert, this.onTap});

  final String label;
  final String value;
  final String? sub;
  final Color? alert;

  /// Set when the figure leads somewhere, such as the list it counts.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.s5, vertical: AppTokens.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: alert == null ? null : StatusChip.readable(alert!, theme.brightness),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (sub != null) ...[const SizedBox(height: 2), Text(sub!, style: quiet)],
            ],
          ),
        ),
      ),
    );
  }
}

/// Nothing here yet: what would be, and at most one way to change that.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTokens.s6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: AppTokens.s3),
              Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              if (message != null) ...[
                const SizedBox(height: 4),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              if (action != null) ...[const SizedBox(height: AppTokens.s5), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// The one button that takes money: Charge, Collect. Orange, and the only
/// orange thing on a screen.
class MoneyButton extends StatelessWidget {
  const MoneyButton({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => FilledButton(
        style: AppTheme.actionButton(Theme.of(context).colorScheme),
        onPressed: busy ? null : onPressed,
        child: busy
            ? const BusyDot(size: 20)
            : FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)),
      );
}

/// A spinner in the colour of the button or text it stands in for.
class BusyDot extends StatelessWidget {
  const BusyDot({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(strokeWidth: 2, color: DefaultTextStyle.of(context).style.color),
      );
}

/// A dialog's top: what it does, what it is about, and the way out.
class DialogHeader extends StatelessWidget {
  const DialogHeader({super.key, required this.title, this.subtitle, this.onClose, this.trailing});

  final String title;
  final String? subtitle;

  /// Defaults to closing the dialog. A dialog that must not close while it is
  /// saving passes its own.
  final VoidCallback? onClose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s6, AppTokens.s5, AppTokens.s3, AppTokens.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: theme.dialogTheme.titleTextStyle),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ),
          ?trailing,
          IconButton(
            icon: const Icon(Symbols.close_rounded),
            tooltip: 'Close',
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// A dialog's foot: an optional quiet note, then its buttons on the right.
class DialogFooter extends StatelessWidget {
  const DialogFooter({super.key, this.note, required this.actions});

  final String? note;
  final List<Widget> actions;

  /// What the shop is promised about anything saved on this computer.
  static const offlineNote = 'Works offline. Syncs when you are back online.';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s6, AppTokens.s3, AppTokens.s6, AppTokens.s5),
      child: Row(
        children: [
          Expanded(
            child: note == null
                ? const SizedBox.shrink()
                : Text(
                    note!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
          ),
          for (final a in actions) ...[const SizedBox(width: AppTokens.s2), a],
        ],
      ),
    );
  }
}

/// A line in a drop-down menu: its icon, then its name.
PopupMenuItem<T> menuItem<T>(T value, IconData icon, String label, {Color? color}) => PopupMenuItem<T>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 14),
          Flexible(child: Text(label, style: color == null ? null : TextStyle(color: color))),
        ],
      ),
    );

/// A form field with its name above it, and a line of help below.
class LabeledField extends StatelessWidget {
  const LabeledField({super.key, required this.label, required this.child, this.helper, this.required = false});

  final String label;
  final Widget child;
  final String? helper;
  final bool required;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            text: label,
            children: [if (required) TextSpan(text: ' *', style: TextStyle(color: scheme.error))],
          ),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 6),
        child,
        if (helper != null) ...[
          const SizedBox(height: 4),
          Text(helper!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

/// A field that opens a picker instead of taking typing. It looks like the
/// text fields it sits beside.
class PickerField extends StatelessWidget {
  const PickerField({super.key, required this.value, required this.hint, required this.icon, required this.onTap});

  final String? value;
  final String hint;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value ?? hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: value == null ? scheme.onSurfaceVariant : scheme.onSurface,
                    fontSize: 15,
                  ),
                ),
              ),
              Icon(Symbols.arrow_drop_down_rounded, size: 24, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// The product a stock dialog is about, and how many there are now.
class StockNow extends StatelessWidget {
  const StockNow({super.key, required this.sku, required this.quantity, required this.empty});

  final String sku;
  final String quantity;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('In stock now', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                Text(sku, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Text(
            quantity,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: empty ? scheme.error : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// What saving will do, said before it is done. Green for more, amber for less.
class ResultNote extends StatelessWidget {
  const ResultNote(this.text, {super.key, required this.positive});

  final String text;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final color = positive ? AppTokens.brandSuccess : AppTokens.brandWarning;
    final ink = StatusChip.readable(color, Theme.of(context).brightness);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Row(
        children: [
          Icon(positive ? Symbols.arrow_upward_rounded : Symbols.arrow_downward_rounded, size: 18, color: ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
