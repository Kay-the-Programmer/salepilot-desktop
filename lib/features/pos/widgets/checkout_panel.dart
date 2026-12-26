import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/sale_date.dart';
import '../../../core/theme.dart';
import '../../../data/models/customer.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../shared/tap_guard.dart';
import '../../auth/auth_controller.dart';
import '../cart_controller.dart';
import 'customer_capture_dialog.dart';
import '../../../core/tax/tax_label.dart';
import '../../../shared/app_ui.dart';
import '../quick_tender.dart';

/// Panel width below which the surrounding furniture is stripped back: payment
/// methods other than the chosen one, and the buttons above them, become icons. Measured on the PANEL, not the screen — the cart is a sidebar
/// on a wide window and a drawer on a narrow one, so its own width is what
/// decides whether a label fits.
const double kTightCheckoutWidth = 340;

class CheckoutPanel extends ConsumerStatefulWidget {
  const CheckoutPanel({
    super.key,
    required this.settings,
    required this.customers,
    required this.onCharge,
    required this.onInvoice,
    required this.onHold,
    required this.busy,
    this.cashFocusNode,
    this.onSaveToBill,
    this.activeBillLabel,
  });

  final StoreSettings settings;
  final List<Customer> customers;
  final VoidCallback onCharge;

  /// Complete the sale as an unpaid invoice billed to the selected customer.
  ///
  /// Answers true only when the invoice was actually raised. The caller needs
  /// to know: when the cashier backs out, the customer this flow attached has
  /// to come off the cart again.
  final Future<bool> Function() onInvoice;
  final VoidCallback onHold;
  final bool busy;

  /// Hospitality only. Puts the order on an open bill instead of taking money
  /// now — the move a venue makes constantly, and one Hold cannot serve: a
  /// held sale lives on this device alone, with no name, and the till at the
  /// bar cannot see it. Null for a shop, which renders no such button.
  final VoidCallback? onSaveToBill;

  /// The bill this cart came off, so the button reads "add to it".
  final String? activeBillLabel;

  /// Supplied by the POS screen so the barcode listener knows this field is a
  /// keyboard target — a scan landing mid-amount must be read as a scan, not
  /// typed into the cash box.
  final FocusNode? cashFocusNode;

  @override
  ConsumerState<CheckoutPanel> createState() => _CheckoutPanelState();
}

class _CheckoutPanelState extends ConsumerState<CheckoutPanel> with TapGuard {
  final _discountCtrl = TextEditingController(text: '');
  final _cashCtrl = TextEditingController();
  final _mobileIdCtrl = TextEditingController();
  FocusNode? _ownedCashFocus;
  bool _showDiscount = false;
  bool _summaryOpen = false;

  /// The POS screen's node when it supplied one, otherwise our own — the panel
  /// is used directly in tests, where there is no screen to pass one down.
  FocusNode get _cashFocus => widget.cashFocusNode ?? (_ownedCashFocus ??= FocusNode());

  @override
  void dispose() {
    _discountCtrl.dispose();
    _cashCtrl.dispose();
    _mobileIdCtrl.dispose();
    _ownedCashFocus?.dispose();
    super.dispose();
  }

  /// Put the caret in the cash box the moment cash becomes the way this sale is
  /// being paid, so the amount can be typed (or a tender chip tapped) without
  /// reaching for the mouse first.
  void _focusCashIfReady(CartState cart) {
    final isCash = widget.settings.isCashMethod(cart.paymentMethod);
    if (isCash && cart.items.isNotEmpty && !_cashFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _cashFocus.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // ref.watch / ref.listen must run in build itself, not inside the
    // LayoutBuilder callback — so the panel reads its state here and hands the
    // layout decision (tight or not) down.
    final cart = ref.watch(cartProvider);
    final totals = cart.totals();
    final saleDate = ref.watch(saleDateProvider);
    final scheme = Theme.of(context).colorScheme;
    final methods = widget.settings.effectiveMethods;

    // When the cart empties (sale completed, held, or cleared) reset the local
    // input fields so a stale cash amount / open discount doesn't linger into
    // the next sale. The cart keeps the chosen payment method by design, so the
    // cash section is also gated on having items below.
    ref.listen<CartState>(cartProvider, (prev, next) {
      final wasNonEmpty = prev?.items.isNotEmpty ?? false;
      if (wasNonEmpty && next.items.isEmpty) {
        _cashCtrl.clear();
        _discountCtrl.clear();
        if (_showDiscount) setState(() => _showDiscount = false);
      }
      // A held sale brings its own discount back; the box follows the cart.
      if (prev?.discount != next.discount) {
        final typed = double.tryParse(_discountCtrl.text) ?? 0;
        if ((typed - next.discount).abs() > 0.0001) {
          _discountCtrl.text = next.discount == 0 ? '' : next.discount.toString().replaceFirst(RegExp(r'\.0$'), '');
          if (next.discount > 0) setState(() => _showDiscount = true);
        }
      }
      // The ID belongs to one payment: a new sale or tender starts empty.
      if (next.mobileMoneyId.isEmpty && _mobileIdCtrl.text.trim().isNotEmpty) _mobileIdCtrl.clear();
      // Focus follows the two things that make cash entry live: choosing cash,
      // and the first item landing in an empty cart.
      final methodChanged = prev?.paymentMethod != next.paymentMethod;
      final becameNonEmpty = !(prev?.items.isNotEmpty ?? false) && next.items.isNotEmpty;
      if (methodChanged || becameNonEmpty) _focusCashIfReady(next);

      // The cart is the truth for the tendered amount; the box follows it.
      // This is what lets a barcode scanned into the focused cash field be
      // wiped (the POS screen zeroes the amount) instead of leaving the digits
      // sitting there as a tender.
      if (prev?.cashReceived != next.cashReceived) {
        final shown = double.tryParse(_cashCtrl.text) ?? 0;
        if ((shown - next.cashReceived).abs() > 0.005) {
          _cashCtrl.text = next.cashReceived == 0 ? '' : next.cashReceived.toStringAsFixed(2);
          _cashCtrl.selection = TextSelection.collapsed(offset: _cashCtrl.text.length);
        }
      }
    });
    final isCash = widget.settings.isCashMethod(cart.paymentMethod);
    final canCharge =
        cart.items.isNotEmpty &&
        cart.paymentMethod != null &&
        (!isCash || cart.cashReceived >= totals.total) &&
        !widget.busy;
    final changeDue = (cart.cashReceived - totals.total).clamp(0, double.infinity).toDouble();
    final cashShort = isCash && cart.cashReceived > 0 && cart.cashReceived < totals.total;

    return LayoutBuilder(
      builder: (context, constraints) => _content(
        tight: constraints.maxWidth < kTightCheckoutWidth,
        // Given a height to live in, everything above the Charge button scrolls
        // and the button itself stays put.
        pinned: constraints.hasBoundedHeight,
        cart: cart,
        totals: totals,
        scheme: scheme,
        methods: methods,
        isCash: isCash,
        canCharge: canCharge,
        changeDue: changeDue,
        cashShort: cashShort,
        saleDate: saleDate,
      ),
    );
  }

  Widget _content({
    required bool tight,
    required bool pinned,
    required CartState cart,
    required CartTotals totals,
    required ColorScheme scheme,
    required List methods,
    required bool isCash,
    required bool canCharge,
    required double changeDue,
    required bool cashShort,
    required DateTime? saleDate,
  }) {
    final details = Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s2, AppTokens.s4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The breakdown folds behind the big total at EVERY width, not just a
          // narrow one: what a cashier acts on is the amount to say out loud,
          // and three extra rows were most of what pushed the Charge button off
          // a 768px screen. Tap the total to check the arithmetic.
          if (_summaryOpen) _summary(totals, scheme),
          _bigTotal(totals.total, scheme),
          // An exchange that leaves the shop owing money has to be unmissable —
          // the cashier must hand this back, and the Charge button will read
          // zero.
          if (totals.refundDue > 0) ...[
            const SizedBox(height: AppTokens.s1),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTokens.brandWarning.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Give back', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  Text(
                    formatCurrency(totals.refundDue, widget.settings),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppTokens.s2),
          _miniActions(cart, totals, scheme, tight),
          if (_showDiscount) ...[const SizedBox(height: AppTokens.s1), _discountField(cart, scheme)],
          SizedBox(height: tight ? AppTokens.s2 : AppTokens.s3),
          _paymentMethods(methods, cart.paymentMethod, scheme, tight),
          // Only show the cash-received entry while there's an active sale.
          // After completing/clearing a sale the cart is empty (method is kept
          // for the next sale), so this collapses back to hidden.
          if (isCash && cart.items.isNotEmpty) ...[
            const SizedBox(height: AppTokens.s2),
            _cashInput(scheme, totals.total, cart.cashReceived, changeDue, cashShort, canCharge),
          ],
          if (cart.items.isNotEmpty && widget.settings.isMobileMoneyMethod(cart.paymentMethod)) ...[
            const SizedBox(height: AppTokens.s2),
            TextField(
              controller: _mobileIdCtrl,
              decoration: const InputDecoration(labelText: 'Transaction ID (optional)', isDense: true),
              onChanged: ref.read(cartProvider.notifier).setMobileMoneyId,
            ),
          ],
          if (saleDate != null) _saleDateNotice(saleDate),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pinned) Flexible(child: SingleChildScrollView(child: details)) else details,
          // The one thing this panel is for, so it has the row to itself.
          Padding(
            padding: EdgeInsets.fromLTRB(AppTokens.s4, tight ? AppTokens.s2 : AppTokens.s3, AppTokens.s4, AppTokens.s4),
            child: SizedBox(
              height: 52,
              child: MoneyButton(
                label: 'Charge ${formatCurrency(totals.total, widget.settings)}',
                busy: widget.busy,
                onPressed: canCharge ? widget.onCharge : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The standing warning that the till is not on today, because the date
  /// sticks for the next sale too. Today itself needs no row: the calendar
  /// button beside Discount is where an earlier day is chosen.
  Widget _saleDateNotice(DateTime date) {
    final words = MaterialLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(top: AppTokens.s2),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: AppTokens.brandWarning.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: widget.busy ? null : _pickSaleDate,
              child: Text(
                'Recording for ${words.formatMediumDate(date)} ${date.year}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          TextButton(
            onPressed: () => ref.read(saleDateProvider.notifier).state = null,
            child: const Text('Back to today'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickSaleDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final first = earliestSaleDate(cashier: ref.read(authStateProvider).session?.user.role == 'staff');
    final current = ref.read(saleDateProvider) ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first) ? first : current,
      firstDate: first,
      lastDate: today,
      helpText: 'When was this sold?',
    );
    if (picked != null && mounted) {
      ref.read(saleDateProvider.notifier).state = saleDateOrToday(picked);
    }
  }

  Widget _summary(CartTotals totals, ColorScheme scheme) {
    Widget row(String label, String value, {bool dim = false, Color? color}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(color: color ?? (dim ? scheme.onSurfaceVariant : scheme.onSurface), fontSize: 13),
            ),
            Text(
              value,
              style: TextStyle(
                color: color ?? (dim ? scheme.onSurfaceVariant : scheme.onSurface),
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        row('Subtotal', formatCurrency(totals.subtotal, widget.settings)),
        if (totals.discountAmount > 0)
          row('Discount', '-${formatCurrency(totals.discountAmount, widget.settings)}', color: AppTokens.brandSuccess),
        if (totals.tax > 0)
          row(
            taxLineLabel(
              netOfGoods: totals.subtotal - totals.discountAmount,
              tax: totals.tax,
              settings: widget.settings,
            ),
            formatCurrency(totals.tax, widget.settings),
            dim: true,
          ),
        if (totals.appliedStoreCredit > 0)
          row('Store credit', '-${formatCurrency(totals.appliedStoreCredit, widget.settings)}', color: scheme.primary),
        if (totals.exchangeCredit > 0)
          row(
            'Exchange credit',
            '-${formatCurrency(totals.exchangeCredit, widget.settings)}',
            color: AppTokens.brandSuccess,
          ),
      ],
    );
  }

  Widget _bigTotal(double total, ColorScheme scheme) {
    return Tooltip(
      message: _summaryOpen ? 'Hide the breakdown' : 'Show the breakdown',
      child: InkWell(
        onTap: () => setState(() => _summaryOpen = !_summaryOpen),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Text(
                'Total',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: scheme.onSurface),
              ),
              Icon(
                _summaryOpen ? Symbols.expand_more_rounded : Symbols.expand_less_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppTokens.s2),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatCurrency(total, widget.settings),
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                      letterSpacing: -0.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What else can be done with this basket: discount it, use the customer's
  /// credit, put it aside, or charge it to their account. Quiet, named, and
  /// above the payment, so Charge below is the only thing that shouts.
  Widget _miniActions(CartState cart, CartTotals totals, ColorScheme scheme, bool tight) {
    // Only a shop that gives credit spends it. Credit already on the sale keeps
    // its button, so it can still be taken off.
    final hasCredit = totals.appliedStoreCredit > 0 ||
        (widget.settings.enableStoreCredit && (cart.customer?.storeCredit ?? 0) > 0);
    final idle = cart.items.isEmpty || widget.busy;
    // Always one row: a second one is what pushes Charge below the fold.
    return LayoutBuilder(
      builder: (context, box) {
        const dateWidth = 44.0;
        final iconOnly = tight || (box.maxWidth - dateWidth - 6) / (hasCredit ? 4 : 3) < 100;
        final buttons = [
          _miniBtn(
            scheme,
            icon: Symbols.sell_rounded,
            label: totals.discountAmount > 0
                ? '-${formatCurrency(totals.discountAmount, widget.settings)}'
                : 'Discount',
            tooltip: 'Add a discount',
            active: totals.discountAmount > 0 || _showDiscount,
            // A discount that IS applied keeps its label even when tight — the
            // figure is the point, and hiding it would hide money.
            iconOnly: iconOnly && totals.discountAmount <= 0,
            onTap: () => setState(() => _showDiscount = !_showDiscount),
          ),
          // A venue gets "To bill" where a shop gets Hold. The same slot because
          // it is the same gesture — put this order aside — and a venue offered
          // both would be choosing between a shared bill and a note on one
          // machine.
          if (widget.onSaveToBill != null)
            _miniBtn(
              scheme,
              icon: Symbols.table_restaurant_rounded,
              label: 'To bill',
              tooltip: widget.activeBillLabel != null
                  ? 'Add to ${widget.activeBillLabel}'
                  : 'Save this order to a bill',
              iconOnly: iconOnly,
              onTap: idle ? null : widget.onSaveToBill,
            )
          else
            _miniBtn(
              scheme,
              icon: Symbols.pause_circle_rounded,
              label: 'Hold',
              tooltip: 'Put this sale aside',
              iconOnly: iconOnly,
              onTap: idle ? null : widget.onHold,
            ),
          // Charge to account — a credit sale for a regular who settles later,
          // called what the web till calls it. Without a customer it opens the
          // picker first, because an invoice has to be billed to somebody — and
          // then goes straight on to the confirmation, rather than dropping the
          // cashier back at the till to press the same button again.
          _miniBtn(
            scheme,
            icon: Symbols.receipt_long_rounded,
            label: 'Pay later',
            tooltip: cart.customer == null ? 'Invoice a customer' : 'Charge to ${cart.customer!.name}\'s account',
            iconOnly: iconOnly,
            onTap: idle ? null : _invoiceFlow,
          ),
          if (hasCredit)
            _miniBtn(
              scheme,
              icon: Symbols.account_balance_wallet_rounded,
              label: totals.appliedStoreCredit > 0 ? 'Credit applied' : 'Use credit',
              tooltip: 'Pay with their store credit',
              active: totals.appliedStoreCredit > 0,
              iconOnly: iconOnly && totals.appliedStoreCredit <= 0,
              onTap: () => ref.read(cartProvider.notifier).applyStoreCredit(),
            ),
        ];
        return Row(
          children: [
            for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: b)],
            const SizedBox(width: 6),
            SizedBox(
              width: dateWidth,
              child: _miniBtn(
                scheme,
                icon: Symbols.event_rounded,
                label: 'Sale date',
                tooltip: 'Record a sale from an earlier day',
                active: ref.read(saleDateProvider) != null,
                iconOnly: true,
                onTap: widget.busy ? null : _pickSaleDate,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _miniBtn(
    ColorScheme scheme, {
    required IconData icon,
    required String label,
    required String tooltip,
    required VoidCallback? onTap,
    bool active = false,
    bool iconOnly = false,
  }) {
    final color = onTap == null
        ? scheme.onSurface.withValues(alpha: 0.38)
        : (active ? scheme.onSecondaryContainer : scheme.primary);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? scheme.secondaryContainer : scheme.surfaceContainerLow,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: color),
                if (!iconOnly) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _discountField(CartState cart, ColorScheme scheme) {
    return TextField(
      controller: _discountCtrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      autofocus: true,
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Discount',
        suffixIcon: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: SegmentedButton<DiscountType>(
            showSelectedIcon: false,
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 8, vertical: 0)),
            ),
            segments: [
              ButtonSegment(value: DiscountType.amount, label: Text(widget.settings.currencySymbol)),
              const ButtonSegment(value: DiscountType.percentage, label: Text('%')),
            ],
            selected: {cart.discountType},
            onSelectionChanged: (set) {
              ref.read(cartProvider.notifier).setDiscount(double.tryParse(_discountCtrl.text) ?? 0, set.first);
            },
          ),
        ),
      ),
      onChanged: (v) => ref.read(cartProvider.notifier).setDiscount(double.tryParse(v) ?? 0, cart.discountType),
    );
  }

  Widget _paymentMethods(List methods, String? selected, ColorScheme scheme, bool tight) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: methods.asMap().entries.map<Widget>((entry) {
        final i = entry.key;
        final m = entry.value;
        final isSelected = selected == m.name;
        // The selected method keeps its name even when tight — that one label
        // is how the cashier confirms what they are taking.
        final showLabel = !tight || isSelected;
        // Matches the F2..F5 bindings in pos_screen.dart.
        final shortcut = i < 4 ? ' (F${i + 2})' : '';
        return Tooltip(
          message: '${m.name}$shortcut',
          child: Material(
            color: isSelected ? scheme.secondaryContainer : Colors.transparent,
            shape: StadiumBorder(side: isSelected ? BorderSide.none : BorderSide(color: scheme.outlineVariant)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => ref.read(cartProvider.notifier).setPaymentMethod(m.name),
              child: Container(
                height: 40,
                padding: EdgeInsets.symmetric(horizontal: showLabel ? 12 : 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _iconForMethod(m.name),
                      size: 18,
                      fill: isSelected ? 1 : 0,
                      color: isSelected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                    ),
                    if (showLabel) ...[
                      const SizedBox(width: 6),
                      Text(
                        m.name,
                        style: TextStyle(
                          color: isSelected ? scheme.onSecondaryContainer : scheme.onSurface,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  IconData _iconForMethod(String name) {
    final n = name.toLowerCase();
    if (n.contains('cash')) return Symbols.payments_rounded;
    if (n.contains('card')) return Symbols.credit_card_rounded;
    if (n.contains('mobile') || n.contains('mtn') || n.contains('airtel') || n.contains('lenco')) {
      return Symbols.smartphone_rounded;
    }
    if (n.contains('bank') || n.contains('transfer')) return Symbols.account_balance_rounded;
    return Symbols.credit_card_rounded;
  }

  Widget _cashInput(ColorScheme scheme, double total, double received, double changeDue, bool short, bool canCharge) {
    final ink = short ? scheme.error : StatusChip.readable(AppTokens.brandSuccess, Theme.of(context).brightness);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _cashCtrl,
          focusNode: _cashFocus,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          // Enter finishes the sale from the field the cashier is already in,
          // so a cash sale never needs the mouse.
          onSubmitted: (_) {
            if (canCharge) widget.onCharge();
          },
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: scheme.onSurface,
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Cash received',
            prefixText: '${widget.settings.currencySymbol} ',
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            // The answer sits where the amount was typed: what to hand back,
            // or how much is still missing.
            suffixIcon: received <= 0
                ? null
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(
                      short
                          ? '${formatCurrency(total - received, widget.settings)} short'
                          : 'Change ${formatCurrency(changeDue, widget.settings)}',
                      style: TextStyle(
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints(),
          ),
          onChanged: (v) => ref.read(cartProvider.notifier).setCashReceived(double.tryParse(v) ?? 0),
        ),
        const SizedBox(height: AppTokens.s2),
        // The amounts likely to be handed over, exact first.
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final a in quickTenderAmounts(total)) _quickCashChip(scheme, a, selected: received == a)],
        ),
      ],
    );
  }

  Widget _quickCashChip(ColorScheme scheme, double amount, {required bool selected}) {
    return Material(
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          _cashCtrl.text = amount.toStringAsFixed(amount.truncateToDouble() == amount ? 0 : 2);
          ref.read(cartProvider.notifier).setCashReceived(amount);
        },
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            widthFactor: 1,
            child: Text(
              formatCurrency(amount, widget.settings),
              style: TextStyle(
                color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<Customer?> _pickCustomer() async {
    // The capture dialog attaches whoever it ends up with — found or newly
    // saved — so there is nothing to set here.
    return CustomerCaptureDialog.show(
      context,
      customers: widget.customers,
      reason: 'An invoice has to be billed to somebody.',
    );
  }

  /// Charge the basket to a customer's account, end to end.
  ///
  /// Picking a customer and confirming the charge are two steps of ONE action,
  /// so they run as one: choosing a customer used to just set them on the cart
  /// and stop, leaving the cashier looking at the till wondering what happened
  /// until they pressed the same button a second time.
  ///
  /// Backing out at either step abandons the whole thing. In particular, a
  /// customer attached only to raise this invoice is detached again on cancel —
  /// otherwise "Cancel" merely closed the dialog and left the cart changed. A
  /// customer who was already on the cart before this started is left alone;
  /// they were not part of what is being cancelled.
  /// Guarded: the customer picker is awaited before anything is recorded, so
  /// a double-click used to stack two pickers and then raise two invoices.
  Future<void> _invoiceFlow() => guard(_invoiceFlowGuarded, tag: 'invoice');

  Future<void> _invoiceFlowGuarded() async {
    final hadCustomer = ref.read(cartProvider).customer != null;
    if (!hadCustomer) {
      final picked = await _pickCustomer();
      if (picked == null) return; // dismissed the picker — nothing to invoice
      if (!mounted) return;
    }

    final invoiced = await widget.onInvoice();
    if (!invoiced && !hadCustomer && mounted) {
      ref.read(cartProvider.notifier).setCustomer(null);
    }
  }
}
