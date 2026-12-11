import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/models/customer_order.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/tap_guard.dart';
import '../table_tent_pdf.dart';

/// Setting up table ordering: the codes customers scan, the offers they see,
/// and the members it brings in.
///
/// One screen because it is one job, done once: print the codes, switch it on,
/// and after that the till only ever looks at the order queue. Three sections
/// rather than three screens for the same reason.
class TableCodesDialog extends ConsumerStatefulWidget {
  const TableCodesDialog({super.key, required this.settings, required this.canManage});

  final StoreSettings settings;

  /// Printing and reading the codes is a floor job; switching table ordering
  /// on, renaming a code or publishing an offer is the owner's. The server
  /// enforces this too — this only keeps the buttons honest.
  final bool canManage;

  static Future<void> show(BuildContext context, StoreSettings settings, bool canManage) =>
      showDialog<void>(
        context: context,
        builder: (_) => TableCodesDialog(settings: settings, canManage: canManage),
      );

  @override
  ConsumerState<TableCodesDialog> createState() => _TableCodesDialogState();
}

class _TableCodesDialogState extends ConsumerState<TableCodesDialog> with TapGuard {
  List<QrOrderCode> _codes = const [];
  QrOrderSettings _qr = QrOrderSettings();
  List<StorePromotion> _promotions = const [];
  List<QrMember> _members = const [];
  int _optedIn = 0;
  int _memberCount = 0;

  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = ref.read(qrOrdersRepositoryProvider);
    try {
      final codes = await repo.listCodes();
      // Offers and members are a nice-to-have on this screen; a failure there
      // must not hide the codes, which are the reason anyone opened it.
      final offers = await repo.listPromotions().catchError(
            (_) => (promotions: const <StorePromotion>[], optedInMembers: 0, memberCount: 0),
          );
      final members = await repo.listMembers().catchError((_) => const <QrMember>[]);
      if (!mounted) return;
      setState(() {
        _codes = codes.codes;
        _qr = codes.settings;
        _promotions = offers.promotions;
        _optedIn = offers.optedInMembers;
        _memberCount = offers.memberCount;
        _members = members;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No connection — table codes are kept on the server, so they need one.';
        _loading = false;
      });
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // --- The switch ------------------------------------------------------

  Future<void> _setEnabled(bool on) async {
    final before = _qr;
    setState(() => _qr = _qr.copyWith(enabled: on));
    try {
      final saved = await ref.read(qrOrdersRepositoryProvider).saveSettings(enabled: on);
      if (!mounted) return;
      setState(() => _qr = saved);
      _say(on
          ? 'Table ordering is on. Customers who scan a code can order.'
          : 'Table ordering is off. The codes stop working until you switch it back on.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _qr = before);
      _say(e is ApiException ? e.message : 'That did not save.');
    }
  }

  Future<void> _editReward() async {
    final result = await showDialog<({double percent, int days, String welcome})>(
      context: context,
      builder: (_) => _RewardDialog(settings: _qr),
    );
    if (result == null) return;
    try {
      final saved = await ref.read(qrOrdersRepositoryProvider).saveSettings(
            birthdayDiscountPercent: result.percent,
            birthdayWindowDays: result.days,
            welcomeMessage: result.welcome,
          );
      if (!mounted) return;
      setState(() => _qr = saved);
      _say('Saved.');
    } catch (e) {
      _say(e is ApiException ? e.message : 'That did not save.');
    }
  }

  // --- Codes -----------------------------------------------------------

  /// Numbering carries on from the highest "Table n" already printed, so a
  /// venue that adds ten more tables does not get ten refusals.
  Future<void> _addTables() async {
    final highest = _codes.fold<int>(0, (n, c) {
      final m = RegExp(r'^\s*table\s+(\d+)\s*$', caseSensitive: false).firstMatch(c.label);
      final v = m == null ? 0 : int.tryParse(m.group(1)!) ?? 0;
      return v > n ? v : n;
    });
    final labels = [for (var i = 1; i <= 10; i++) 'Table ${highest + i}'];
    try {
      final made = await ref.read(qrOrdersRepositoryProvider).createCodes(labels);
      if (!mounted) return;
      _say(made.codes.isEmpty
          ? 'Those already exist.'
          : '${made.codes.length} code${made.codes.length == 1 ? '' : 's'} added.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'Those codes were not created.');
    }
  }

  Future<void> _addOne() async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) => const _LabelDialog(title: 'New code', hint: 'Patio'),
    );
    if (label == null || label.trim().isEmpty) return;
    try {
      final made = await ref.read(qrOrdersRepositoryProvider).createCodes([label.trim()]);
      if (!mounted) return;
      _say(made.codes.isEmpty ? 'A live code is already called that.' : 'Added ${label.trim()}.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'That code was not created.');
    }
  }

  Future<void> _rename(QrOrderCode code) async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) => _LabelDialog(title: 'Rename ${code.label}', hint: code.label),
    );
    if (label == null || label.trim().isEmpty || label.trim() == code.label) return;
    try {
      await ref.read(qrOrdersRepositoryProvider).updateCode(code.id, label: label.trim());
      if (!mounted) return;
      _say('Renamed. The printed code still works — only its name changed.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'That did not save.');
    }
  }

  Future<void> _setCodeActive(QrOrderCode code, bool active) async {
    try {
      await ref.read(qrOrdersRepositoryProvider).updateCode(code.id, active: active);
      if (!mounted) return;
      _say(active
          ? '${code.label} works again.'
          : '${code.label} is retired. Scanning it now shows nothing.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'That did not save.');
    }
  }

  Future<void> _print(List<QrOrderCode> codes) async {
    if (codes.isEmpty) {
      _say('No codes to print yet.');
      return;
    }
    final doc = await buildTableTentsPdf(
      codes,
      widget.settings,
      welcomeMessage: _qr.welcomeMessage,
    );
    await Printing.layoutPdf(
      onLayout: (_) async => doc.save(),
      name: 'table-codes-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
    );
  }

  Future<void> _copy(QrOrderCode code) async {
    await Clipboard.setData(ClipboardData(text: code.url));
    _say('Link for ${code.label} copied.');
  }

  void _blowUp(QrOrderCode code) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(code.label),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Big enough to be scanned straight off this screen, which is
              // how a venue tests a code before printing anything.
              QrImageView(
                data: code.url,
                size: 280,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.all(12),
              ),
              const SizedBox(height: AppTokens.s3),
              SelectableText(
                code.url,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  // --- Offers ----------------------------------------------------------

  Future<void> _addOffer() async {
    final result = await showDialog<({String title, String body})>(
      context: context,
      builder: (_) => const _OfferDialog(),
    );
    if (result == null) return;
    try {
      await ref
          .read(qrOrdersRepositoryProvider)
          .createPromotion(title: result.title, body: result.body);
      if (!mounted) return;
      _say('Offer published. Members see it when they scan in.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'That offer was not published.');
    }
  }

  Future<void> _toggleOffer(StorePromotion offer) async {
    try {
      await ref
          .read(qrOrdersRepositoryProvider)
          .updatePromotion(offer.id, active: !offer.active);
      if (!mounted) return;
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'That did not save.');
    }
  }

  Future<void> _textOffer(StorePromotion offer) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Text this offer?'),
        content: Text(
          _optedIn == 0
              ? 'No member has agreed to hear about offers yet, so this would reach nobody.'
              : 'It goes to $_optedIn member${_optedIn == 1 ? '' : 's'} who agreed to hear '
                  'about offers. Texts are charged to your account.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: _optedIn == 0 ? null : () => Navigator.pop(context, true),
            child: const Text('Send it'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final sent = await ref.read(qrOrdersRepositoryProvider).notifyPromotion(offer.id);
      if (!mounted) return;
      _say(sent == 0
          ? 'Nothing went out.'
          : 'Sent to $sent member${sent == 1 ? '' : 's'}.');
      await _load();
    } catch (e) {
      _say(e is ApiException ? e.message : 'Those texts did not go out.');
    }
  }

  // --- Build -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final live = _codes.where((c) => c.active).toList();

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Table codes')),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: 560,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off, size: 40, color: scheme.onSurfaceVariant),
                        const SizedBox(height: AppTokens.s3),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: AppTokens.s4),
                        OutlinedButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  )
                : DefaultTabController(
                    length: 3,
                    child: Column(
                      children: [
                        _switchRow(context, live.length),
                        const SizedBox(height: AppTokens.s2),
                        TabBar(
                          tabs: [
                            const Tab(text: 'Codes'),
                            Tab(text: 'Offers (${_promotions.where((p) => p.active).length})'),
                            Tab(text: 'Members ($_memberCount)'),
                          ],
                        ),
                        Expanded(
                          child: TabBarView(
                            children: [
                              _codesTab(context, live),
                              _offersTab(context),
                              _membersTab(context),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  Widget _switchRow(BuildContext context, int liveCount) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppTokens.s3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Let customers order from their table',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  _qr.enabled
                      ? '$liveCount code${liveCount == 1 ? '' : 's'} live · birthday '
                          '${_qr.birthdayDiscountPercent.toStringAsFixed(0)}% off within '
                          '${_qr.birthdayWindowDays} day${_qr.birthdayWindowDays == 1 ? '' : 's'}'
                      : 'Off — a scanned code shows nothing while this is off.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (widget.canManage)
            TextButton(onPressed: _editReward, child: const Text('Birthday reward')),
          Switch(
            value: _qr.enabled,
            onChanged: widget.canManage ? (v) => guard(() => _setEnabled(v), tag: 'switch') : null,
          ),
        ],
      ),
    );
  }

  Widget _codesTab(BuildContext context, List<QrOrderCode> live) {
    final scheme = Theme.of(context).colorScheme;
    final retired = _codes.where((c) => !c.active).toList();

    return ListView(
      padding: const EdgeInsets.only(top: AppTokens.s3),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Print one per table. A customer scans it, joins, and orders — the '
                'order lands in Table orders at the till.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
            if (widget.canManage) ...[
              TextButton.icon(
                onPressed: () => guard(_addOne, tag: 'add-one'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add'),
              ),
              TextButton(
                onPressed: () => guard(_addTables, tag: 'add-ten'),
                child: const Text('+ 10 tables'),
              ),
            ],
            IconButton(
              tooltip: 'Print every live code',
              onPressed: () => guard(() => _print(live), tag: 'print-all'),
              icon: const Icon(Icons.print_outlined),
            ),
          ],
        ),
        if (_codes.isEmpty)
          Padding(
            padding: const EdgeInsets.all(AppTokens.s6),
            child: Text(
              'No codes yet. Add one per table, print them, and stand them on the tables.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final code in live) _codeRow(context, code),
        if (retired.isNotEmpty) ...[
          const SizedBox(height: AppTokens.s4),
          Text(
            'Retired',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant),
          ),
          for (final code in retired) _codeRow(context, code),
        ],
      ],
    );
  }

  Widget _codeRow(BuildContext context, QrOrderCode code) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: AppTokens.s2),
      padding: const EdgeInsets.all(AppTokens.s2),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      ),
      child: Row(
        children: [
          InkWell(
            onTap: () => _blowUp(code),
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(4),
              child: QrImageView(data: code.url, size: 56),
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(code.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(
                  code.active
                      ? (code.scanCount == 0
                          ? 'Not scanned yet'
                          : 'Scanned ${code.scanCount} time${code.scanCount == 1 ? '' : 's'}')
                      : 'Retired',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy the link',
            onPressed: () => _copy(code),
            icon: const Icon(Icons.link, size: 20),
          ),
          IconButton(
            tooltip: 'Print this one',
            onPressed: () => guard(() => _print([code]), tag: 'print-${code.id}'),
            icon: const Icon(Icons.print_outlined, size: 20),
          ),
          if (widget.canManage)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) {
                switch (v) {
                  case 'rename':
                    guard(() => _rename(code), tag: 'rename-${code.id}');
                  case 'retire':
                    guard(() => _setCodeActive(code, false), tag: 'retire-${code.id}');
                  case 'restore':
                    guard(() => _setCodeActive(code, true), tag: 'restore-${code.id}');
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                if (code.active)
                  const PopupMenuItem(value: 'retire', child: Text('Retire'))
                else
                  const PopupMenuItem(value: 'restore', child: Text('Bring back')),
              ],
            ),
        ],
      ),
    );
  }

  Widget _offersTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.only(top: AppTokens.s3),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Members see these when they scan in. The birthday reward is the only '
                'one that comes off an order by itself.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
            if (widget.canManage)
              TextButton.icon(
                onPressed: () => guard(_addOffer, tag: 'add-offer'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New offer'),
              ),
          ],
        ),
        if (_promotions.isEmpty)
          Padding(
            padding: const EdgeInsets.all(AppTokens.s6),
            child: Text(
              'No offers yet.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final offer in _promotions)
          Container(
            margin: const EdgeInsets.only(top: AppTokens.s2),
            padding: const EdgeInsets.all(AppTokens.s3),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        offer.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          decoration: offer.active ? null : TextDecoration.lineThrough,
                        ),
                      ),
                      if ((offer.body ?? '').isNotEmpty)
                        Text(offer.body!, style: const TextStyle(fontSize: 12)),
                      Text(
                        [
                          offer.active ? 'Showing' : 'Not showing',
                          if (offer.notifiedCount > 0) 'texted to ${offer.notifiedCount}',
                        ].join(' · '),
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (widget.canManage) ...[
                  TextButton(
                    onPressed: () => guard(() => _textOffer(offer), tag: 'text-${offer.id}'),
                    child: const Text('Text members'),
                  ),
                  Switch(
                    value: offer.active,
                    onChanged: (_) => guard(() => _toggleOffer(offer), tag: 'toggle-${offer.id}'),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _membersTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.only(top: AppTokens.s3),
      children: [
        Text(
          'Everyone who joined at a table. They are ordinary customers — the same '
          'records the till and your customer list use — so their points come from '
          'the sales they pay for.',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        if (_members.isEmpty)
          Padding(
            padding: const EdgeInsets.all(AppTokens.s6),
            child: Text(
              'Nobody has joined yet.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final m in _members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              [
                if ((m.phone ?? '').isNotEmpty) m.phone!,
                if (m.birthday.isNotEmpty) 'born ${m.birthday}',
                '${m.orders} order${m.orders == 1 ? '' : 's'}',
                if (m.marketingOptIn) 'texts ok',
              ].join(' · '),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            trailing: Text(
              '${m.points} pt${m.points == 1 ? '' : 's'}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
      ],
    );
  }
}

/// One text field, Enter saves. Used for a code's name and for renaming one.
class _LabelDialog extends StatefulWidget {
  const _LabelDialog({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  State<_LabelDialog> createState() => _LabelDialogState();
}

class _LabelDialogState extends State<_LabelDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _ctrl.text.trim();
    if (v.isEmpty) return;
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(labelText: 'Name', hintText: widget.hint),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Save')),
        ],
      );
}

/// The birthday reward, and the line customers read when they scan in.
class _RewardDialog extends StatefulWidget {
  const _RewardDialog({required this.settings});

  final QrOrderSettings settings;

  @override
  State<_RewardDialog> createState() => _RewardDialogState();
}

class _RewardDialogState extends State<_RewardDialog> {
  late final TextEditingController _pct =
      TextEditingController(text: widget.settings.birthdayDiscountPercent.toStringAsFixed(0));
  late final TextEditingController _days =
      TextEditingController(text: '${widget.settings.birthdayWindowDays}');
  late final TextEditingController _welcome =
      TextEditingController(text: widget.settings.welcomeMessage ?? '');

  @override
  void dispose() {
    _pct.dispose();
    _days.dispose();
    _welcome.dispose();
    super.dispose();
  }

  void _submit() {
    final pct = (double.tryParse(_pct.text.trim()) ?? 0).clamp(0, 50).toDouble();
    final days = (int.tryParse(_days.text.trim()) ?? 0).clamp(0, 60);
    Navigator.pop(context, (percent: pct, days: days, welcome: _welcome.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Birthday reward'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A member who gave you their birthday gets this off an order they '
                'send in, around the day itself. Nothing is taken off at the till '
                'until they order.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppTokens.s3),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pct,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '% off', suffixText: '%'),
                    ),
                  ),
                  const SizedBox(width: AppTokens.s3),
                  Expanded(
                    child: TextField(
                      controller: _days,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Days either side',
                        helperText: '0 = the day itself',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.s3),
              TextField(
                controller: _welcome,
                maxLength: 240,
                decoration: const InputDecoration(
                  labelText: 'Line shown on the menu',
                  hintText: 'Kitchen closes at 22:00',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Save')),
        ],
      );
}

/// A new offer: a headline and a line of detail.
class _OfferDialog extends StatefulWidget {
  const _OfferDialog();

  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  final _title = TextEditingController();
  final _body = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _title.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, (title: t, body: _body.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New offer'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _title,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Offer',
                  hintText: 'Two-for-one on draught',
                ),
              ),
              const SizedBox(height: AppTokens.s3),
              TextField(
                controller: _body,
                decoration: const InputDecoration(
                  labelText: 'Details',
                  hintText: 'Thursdays, 17:00–19:00',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Publish')),
        ],
      );
}
