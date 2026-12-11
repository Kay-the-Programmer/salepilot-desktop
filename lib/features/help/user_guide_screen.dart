import 'package:flutter/material.dart';

import '../../core/responsive.dart';
import '../../core/theme.dart';
import 'guide_content.g.dart';

/// The user guide.
///
/// The words are not in this file. They are written once in the web repo at
/// `salepilot/docs/user-guide/` and compiled into `guide_content.g.dart` by
/// `npm run guide:build`, which compiles the same guide into the web and
/// Android apps. Only the articles that apply to this app are in the generated
/// file, so nothing here can tell a cashier to tap something a Windows till
/// does not have.
///
/// This file is the reading experience: chapters down the side on a real
/// window, one article open at a time, and a search that reads the prose rather
/// than only the titles — because people search for the words in front of them
/// ("cut off", "locked", "short"), not for our headings.
class UserGuideScreen extends StatefulWidget {
  const UserGuideScreen({super.key});

  static Future<void> show(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const UserGuideScreen()),
      );

  @override
  State<UserGuideScreen> createState() => _UserGuideScreenState();
}

class _UserGuideScreenState extends State<UserGuideScreen> {
  final _search = TextEditingController();
  int _section = 0;
  String _query = '';

  /// Which article is open, by id. One at a time: a chapter rendered as one
  /// long wall of prose is the thing nobody reads.
  String? _open;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Articles matching every word typed, across every chapter.
  List<_Hit> get _hits {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final terms = q.split(RegExp(r'\s+'));
    final out = <_Hit>[];
    for (final section in kGuideSections) {
      for (final article in section.articles) {
        final haystack = article.haystack;
        if (terms.every(haystack.contains)) out.add(_Hit(section, article));
      }
    }
    return out;
  }

  void _pickSection(int index) {
    setState(() {
      _section = index;
      _open = null;
      _query = '';
      _search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final searching = _query.trim().isNotEmpty;
    final wide = !context.isMedium;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: 'Back',
        ),
        titleSpacing: 0,
        title: const Row(
          children: [
            Icon(Icons.menu_book_outlined, size: 22),
            SizedBox(width: AppTokens.s3),
            Text('User guide'),
          ],
        ),
      ),
      body: Column(
        children: [
          _SearchBar(
            controller: _search,
            onChanged: (value) => setState(() {
              _query = value;
              _open = null;
            }),
          ),
          const Divider(height: 1),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 268,
                        child: _ChapterList(
                          active: searching ? -1 : _section,
                          onPick: _pickSection,
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: _body(searching)),
                    ],
                  )
                : Column(
                    children: [
                      if (!searching)
                        _ChapterStrip(active: _section, onPick: _pickSection),
                      Expanded(child: _body(searching)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _body(bool searching) {
    if (searching) {
      final hits = _hits;
      if (hits.isEmpty) return const _NoResults();
      return _Articles(
        header: _Header(
          title: 'Search the guide',
          summary:
              '${hits.length} ${hits.length == 1 ? 'answer' : 'answers'} for "${_query.trim()}"',
        ),
        articles: [for (final hit in hits) (hit.article, hit.section.title)],
        open: _open,
        onToggle: (id) => setState(() => _open = _open == id ? null : id),
      );
    }

    final section = kGuideSections[_section];
    return _Articles(
      header: _Header(title: section.title, summary: section.summary),
      articles: [for (final article in section.articles) (article, null)],
      open: _open,
      onToggle: (id) => setState(() => _open = _open == id ? null : id),
    );
  }
}

class _Hit {
  const _Hit(this.section, this.article);
  final GuideSection section;
  final GuideArticle article;
}

/* ------------------------------------------------------------------- chrome */

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppTokens.s3),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: 'Search the guide — try refund, printer, stock take',
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Clear',
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
        ),
      ),
    );
  }
}

/// Semantic icon key → icon. The web and Android apps keep their own maps.
IconData _sectionIcon(String key) => switch (key) {
      'start' => Icons.rocket_launch_outlined,
      'till' => Icons.point_of_sale_outlined,
      'stock' => Icons.inventory_2_outlined,
      'customers' => Icons.people_outline,
      'buying' => Icons.local_shipping_outlined,
      'money' => Icons.account_balance_outlined,
      'docs' => Icons.description_outlined,
      'hospitality' => Icons.restaurant_menu_outlined,
      'rooms' => Icons.hotel_outlined,
      'shops' => Icons.domain_outlined,
      'staff' => Icons.manage_accounts_outlined,
      'settings' => Icons.settings_outlined,
      'billing' => Icons.card_membership_outlined,
      _ => Icons.help_outline,
    };

class _ChapterList extends StatelessWidget {
  const _ChapterList({required this.active, required this.onPick});

  final int active;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.s2, horizontal: AppTokens.s2),
      itemCount: kGuideSections.length,
      itemBuilder: (context, i) {
        final section = kGuideSections[i];
        final on = i == active;
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            color: on ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusLg),
            child: ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              ),
              leading: Icon(
                _sectionIcon(section.icon),
                size: 20,
                color: on ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
              ),
              title: Text(
                section.title,
                style: TextStyle(
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  color: on ? scheme.onPrimaryContainer : scheme.onSurface,
                ),
              ),
              onTap: () => onPick(i),
            ),
          ),
        );
      },
    );
  }
}

/// The chapter picker when the window is too narrow for a side list.
class _ChapterStrip extends StatelessWidget {
  const _ChapterStrip({required this.active, required this.onPick});

  final int active;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppTokens.s3, vertical: AppTokens.s2),
        itemCount: kGuideSections.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppTokens.s2),
        itemBuilder: (context, i) {
          final section = kGuideSections[i];
          return ChoiceChip(
            avatar: Icon(_sectionIcon(section.icon), size: 16),
            label: Text(section.title),
            selected: i == active,
            onSelected: (_) => onPick(i),
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.summary});

  final String title;
  final String summary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 2),
          Text(summary, style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5)),
        ],
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  const _NoResults();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppTokens.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off, size: 48, color: scheme.onSurfaceVariant),
              const SizedBox(height: AppTokens.s3),
              Text(
                'Nothing matches that',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppTokens.s2),
              Text(
                'Try fewer words, or a word you would see on the screen — '
                'refund, printer, locked, margin.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ----------------------------------------------------------------- articles */

class _Articles extends StatelessWidget {
  const _Articles({
    required this.header,
    required this.articles,
    required this.open,
    required this.onToggle,
  });

  final Widget header;

  /// The article, and the chapter it came from when that needs saying (search).
  final List<(GuideArticle, String?)> articles;
  final String? open;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s4, AppTokens.s4, AppTokens.s6),
      itemCount: articles.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Align(alignment: Alignment.centerLeft, child: header),
            ),
          );
        }
        final (article, crumb) = articles[i - 1];
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: _ArticleCard(
              article: article,
              crumb: crumb,
              open: open == article.id,
              onToggle: () => onToggle(article.id),
            ),
          ),
        );
      },
    );
  }
}

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({
    required this.article,
    required this.crumb,
    required this.open,
    required this.onToggle,
  });

  final GuideArticle article;
  final String? crumb;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.s2),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          border: Border.all(
            color: open ? scheme.primary.withValues(alpha: 0.45) : scheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(AppTokens.radius2xl),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(AppTokens.radius2xl),
              child: Padding(
                padding: const EdgeInsets.all(AppTokens.s4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (crumb != null) ...[
                            Text(
                              crumb!.toUpperCase(),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: scheme.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],
                          Text(
                            article.title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            article.summary,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppTokens.s3),
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            if (open) ...[
              Divider(height: 1, color: scheme.outlineVariant),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTokens.s4,
                  AppTokens.s2,
                  AppTokens.s4,
                  AppTokens.s4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final block in article.blocks) _Block(block: block),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------- blocks */

class _Block extends StatelessWidget {
  const _Block({required this.block});

  final GuideBlock block;

  @override
  Widget build(BuildContext context) {
    switch (block.type) {
      case 'steps':
        return Padding(
          padding: const EdgeInsets.only(top: AppTokens.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < block.items.length; i++)
                _ListRow(marker: '${i + 1}', text: block.items[i], numbered: true),
            ],
          ),
        );
      case 'bullets':
        return Padding(
          padding: const EdgeInsets.only(top: AppTokens.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in block.items) _ListRow(marker: null, text: item, numbered: false),
            ],
          ),
        );
      case 'note':
      case 'tip':
      case 'warn':
        return _Callout(type: block.type, text: block.text ?? '');
      default:
        return Padding(
          padding: const EdgeInsets.only(top: AppTokens.s3),
          child: _Prose(block.text ?? ''),
        );
    }
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow({required this.marker, required this.text, required this.numbered});

  final String? marker;
  final String text;
  final bool numbered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (numbered)
            Container(
              width: 21,
              height: 21,
              margin: const EdgeInsets.only(top: 2),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Text(
                marker ?? '',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: scheme.primary,
                ),
              ),
            )
          else
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(top: 9, left: 7, right: 8),
              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
            ),
          SizedBox(width: numbered ? AppTokens.s3 : 0),
          Expanded(child: _Prose(text)),
        ],
      ),
    );
  }
}

class _Callout extends StatelessWidget {
  const _Callout({required this.type, required this.text});

  final String type;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, label, tone) = switch (type) {
      'tip' => (Icons.lightbulb_outline, 'Tip', AppTokens.brandSuccess),
      'warn' => (Icons.warning_amber_rounded, 'Careful', scheme.error),
      _ => (Icons.info_outline, 'Good to know', scheme.primary),
    };

    return Padding(
      padding: const EdgeInsets.only(top: AppTokens.s3),
      child: Container(
        padding: const EdgeInsets.all(AppTokens.s3),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: 0.08),
          border: Border.all(color: tone.withValues(alpha: 0.26)),
          borderRadius: BorderRadius.circular(AppTokens.radiusXl),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 18, color: tone),
            ),
            const SizedBox(width: AppTokens.s2),
            Expanded(child: _Prose('**$label.** $text', size: 13)),
          ],
        ),
      ),
    );
  }
}

/// Guide prose: plain text with `**bold**` for the things you tap.
///
/// A deliberately small parser rather than a markdown package: the guide's
/// prose uses exactly one piece of formatting, and the bold runs are what name
/// the buttons on screen, so they have to survive into the till.
class _Prose extends StatelessWidget {
  const _Prose(this.text, {this.size = 13.5});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(
      fontSize: size,
      height: 1.62,
      color: Theme.of(context).colorScheme.onSurface,
    );
    return Text.rich(
      TextSpan(children: _spans(text, base)),
      style: base,
    );
  }

  static List<TextSpan> _spans(String text, TextStyle base) {
    final spans = <TextSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*');
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        spans.add(TextSpan(text: text.substring(index, match.start)));
      }
      spans.add(TextSpan(
        text: match.group(1),
        style: base.copyWith(fontWeight: FontWeight.w800),
      ));
      index = match.end;
    }
    if (index < text.length) spans.add(TextSpan(text: text.substring(index)));
    return spans;
  }
}
