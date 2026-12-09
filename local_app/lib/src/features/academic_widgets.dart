import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class AcademicHeader extends StatelessWidget {
  const AcademicHeader(this.title,
      {super.key, this.refreshLabel, this.onRefresh});

  final String title;
  final String? refreshLabel;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        BackButton(onPressed: () => context.go('/calendar')),
        const SizedBox(width: 4),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title,
                style: Theme.of(context)
                    .textTheme
                    .headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w900)),
          ),
        ),
        if (refreshLabel != null)
          IconButton.filledTonal(
            tooltip: refreshLabel,
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh),
          ),
      ],
    );
  }
}

class CalendarPeriodHeader extends StatelessWidget {
  const CalendarPeriodHeader({
    super.key,
    required this.title,
    this.detail,
    required this.previousLabel,
    required this.nextLabel,
    required this.onPrevious,
    required this.onNext,
  });

  final String title;
  final String? detail;
  final String previousLabel;
  final String nextLabel;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final arrowStyle = IconButton.styleFrom(
        foregroundColor: theme.colorScheme.onSurfaceVariant);
    return Row(
      children: [
        IconButton(
            tooltip: previousLabel,
            icon: const Icon(Icons.chevron_left),
            style: arrowStyle,
            onPressed: onPrevious),
        Expanded(
          child: Text.rich(
            TextSpan(text: title, children: [
              if (detail != null)
                TextSpan(
                    text: detail,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
        ),
        IconButton(
            tooltip: nextLabel,
            icon: const Icon(Icons.chevron_right),
            style: arrowStyle,
            onPressed: onNext),
      ],
    );
  }
}

/// The date circle and event dot used by both the month and week views.
class CalendarDateMarker extends StatelessWidget {
  const CalendarDateMarker(this.label,
      {super.key,
      required this.isToday,
      required this.selected,
      required this.hasEvent});

  final String label;
  final bool isToday;
  final bool selected;
  final bool hasEvent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? colors.primary
            : isToday
                ? colors.primary.withValues(alpha: .12)
                : Colors.transparent,
      ),
      child: Stack(
        alignment: Alignment.center,
        fit: StackFit.expand,
        children: [
          Center(
            child: Text(label,
                style: TextStyle(
                  color: selected
                      ? colors.onPrimary
                      : isToday
                          ? colors.primary
                          : colors.onSurface,
                  fontWeight:
                      isToday || selected ? FontWeight.w800 : FontWeight.w500,
                )),
          ),
          if (hasEvent)
            Positioned(
              bottom: 4,
              left: 0,
              right: 0,
              child: Center(
                  child: DecoratedBox(
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? colors.onPrimary : colors.secondary),
                child: const SizedBox.square(dimension: 4),
              )),
            ),
        ],
      ),
    );
  }
}

class AcademicNotice extends StatelessWidget {
  const AcademicNotice(this.text,
      {super.key,
      required this.icon,
      this.action,
      this.onPressed,
      this.isError = false});

  final String text;
  final IconData icon;
  final String? action;
  final VoidCallback? onPressed;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final button = action == null
        ? null
        : TextButton(onPressed: onPressed, child: Text(action!));
    return Card(
      child: Padding(
        padding: EdgeInsets.all(isError ? 14 : 24),
        child: isError
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: colors.error),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [Text(text), if (button != null) button])),
                ],
              )
            : Column(children: [
                Icon(icon, size: 42, color: colors.primary),
                const SizedBox(height: 10),
                Text(text, textAlign: TextAlign.center),
                if (button != null) button,
              ]),
      ),
    );
  }
}

class AcademicSection extends StatelessWidget {
  const AcademicSection(this.title, {super.key, this.count, this.date});

  final String title;
  final String? count;
  final String? date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
              header: true,
              child: Text(title,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w900))),
          if (count != null)
            Text(count!,
                style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700)),
          if (date != null)
            Text(date!,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class AcademicTag extends StatelessWidget {
  const AcademicTag(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(label,
            style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class AgendaDateLabel extends StatelessWidget {
  const AgendaDateLabel(this.date, {super.key});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 54),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(DateFormat('MM.dd', 'zh_CN').format(date),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        AcademicTag(DateFormat('E', 'zh_CN').format(date)),
      ]),
    );
  }
}

class AcademicMeta extends StatelessWidget {
  const AcademicMeta(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(
            child: Text(text,
                style: theme.textTheme.bodyMedium?.copyWith(color: color))),
      ],
    );
  }
}
