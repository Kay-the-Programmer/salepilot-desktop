import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../data/models/customer.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../shared/tap_guard.dart';
import '../cart_controller.dart';
import 'customer_capture_dialog.dart';
import '../../../core/tax/tax_label.dart';

/// Panel width below which the surrounding furniture is stripped back: the
/// section caption goes, chips lose their labels, and the secondary buttons
/// become icons. Measured on the PANEL, not the screen — the cart is a sidebar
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

class _CheckoutPanelState extends ConsumerState<CheckoutPanel>
    with TapGuard {
  final _discountCtrl = TextEditingController(text: '');
  final _cashCtrl = TextEditingController();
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
    final canCharge = cart.items.isNotEmpty &&
        cart.paymentMethod != null &&
        (!isCash || cart.cashReceived >= totals.total) &&
        !widget.busy;
    final changeDue = (cart.cashReceived - totals.total).clamp(0, double.infinity).toDouble();
    final cashShort = isCash && cart.cashReceived > 0 && cart.cashReceived < totals.total;

    return LayoutBuilder(
      builder: (context, constraints) => _content(
        tight: constraints.maxWidth < kTightCheckoutWidth,
        cart: cart,
        totals: totals,
        scheme: scheme,
        methods: methods,
        isCash: isCash,
        canCharge: canCharge,
        changeDue: changeDue,
        cashShort: cashShort,
      ),
    );
  }

  Widget _content({
    required bool tight,
    required CartState cart,
    required CartTotals totals,
    required ColorScheme scheme,
    required List methods,
    required bool isCash,
    required bool canCharge,
    required double changeDue,
    required bool cashShort,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.all(AppTokens.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [

          const SizedBox(height: AppTokens.s2),
          // The breakdown folds behind the big total at EVERY width, not just a
          // narrow one: what a cashier acts on is the amount to say out loud,
          // and three extra rows were most of what pushed the Charge button off
          // a 768px screen. Tap the total to check the arithmetic.
          if (_summaryOpen) ...[
            _summary(totals, scheme),
            const SizedBox(height: AppTokens.s2),
          ],
          _bigTotal(totals.total, scheme, tight: true),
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
                  const Text('Give back', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  Text(
                    formatCurrency(totals.refundDue, widget.settings),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppTokens.s2),
          _miniActions(cart, totals, scheme, tight),
          if (_showDiscount) ...[
            const SizedBox(height: AppTokens.s1),
            _discountField(cart, scheme),
          ],
          SizedBox(height: tight ? AppTokens.s2 : AppTokens.s3),
          _paymentMethods(methods, cart.paymentMethod, scheme, tight),
          // Only show the cash-received entry while there's an active sale.
          // After completing/clearing a sale the cart is empty (method is kept
          // for the next sale), so this collapses back to hidden.
          if (isCash && cart.items.isNotEmpty) ...[
            const SizedBox(height: AppTokens.s2),
            _cashInput(scheme, totals.total, changeDue, cashShort, canCharge),
          ],
          SizedBox(height: tight ? AppTokens.s2 : AppTokens.s3),
          Row(
            children: [
              // A venue gets "save to bill" where a shop gets Hold. The same
              // slot because it is the same gesture — put this order aside —
              // and a venue offered both would be choosing between a shared
              // bill and a note on one machine.
              if (widget.onSaveToBill != null)
                SizedBox(
                  width: tight ? 48 : 80,
                  height: 48,
                  child: Tooltip(
                    message: widget.activeBillLabel != null
                        ? 'Add to ${widget.activeBillLabel}'
                        : 'Save this order to a bill',
                    child: OutlinedButton(
                      onPressed:
                          (cart.items.isEmpty || widget.busy) ? null : widget.onSaveToBill,
                      style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                      child: tight
                          ? const Icon(Icons.table_restaurant_outlined, size: 18)
                          : const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.table_restaurant_outlined, size: 16),
                                SizedBox(height: 2),
                                Text('To bill', style: TextStyle(fontSize: 11)),
                              ],
                            ),
                    ),
                  ),
                )
              else
                SizedBox(
                  width: tight ? 48 : 80,
                  height: 48,
                  child: OutlinedButton(
                    onPressed: (cart.items.isEmpty || widget.busy) ? null : widget.onHold,
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                    ),
                    child: tight
                        ? const Icon(Icons.pause_circle_outline, size: 18)
                        : const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.pause_circle_outline, size: 16),
                              SizedBox(height: 2),
                              Text('Hold', style: TextStyle(fontSize: 11)),
                            ],
                          ),
                  ),
                ),
              const SizedBox(width: AppTokens.s1),
              // Charge to account — a credit sale for a regular who settles
              // later. It shares the action row rather than taking a row of its
              // own, which is what kept the Charge button on screen. Without a
              // customer it opens the picker first, because an invoice has to
              // be billed to somebody — and then goes straight on to the
              // confirmation, rather than dropping the cashier back at the till
              // to press the same button again.
              SizedBox(
                width: 48,
                height: 48,
                child: Tooltip(
                  message: cart.customer == null
                      ? 'Invoice a customer'
                      : 'Charge to ${cart.customer!.name}\'s account',
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: (cart.items.isEmpty || widget.busy) ? null : _invoiceFlow,
                    child: const Icon(Icons.receipt_long_outlined, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: AppTokens.s1),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    icon: widget.busy
                        ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                        : const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(
                      widget.busy ? 'Processing…' : 'Charge ${formatCurrency(totals.total, widget.settings)}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                    // Conversion action — vibrant orange per the Velocity system.
                    style: AppTheme.actionButton(scheme),
                    onPressed: canCharge ? widget.onCharge : null,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }




  Widget _summary(CartTotals totals, ColorScheme scheme) {
    Widget row(String label, String value, {bool dim = false, Color? color}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                color: color ?? (dim ? scheme.onSurfaceVariant : scheme.onSurface),
                fontSize: 12,
              ),
            ),
            Text(
              value,
              style: TextStyle(
                color: color ?? (dim ? scheme.onSurfaceVariant : scheme.onSurface),
                fontSize: 12,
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
          row('Discount', '-${formatCurrency(totals.discountAmount, widget.settings)}',
              color: AppTokens.brandSuccess),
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
          row('Store credit', '-${formatCurrency(totals.appliedStoreCredit, widget.settings)}',
              color: scheme.primary),
        if (totals.exchangeCredit > 0)
          row('Exchange credit', '-${formatCurrency(totals.exchangeCredit, widget.settings)}',
              color: AppTokens.brandSuccess),
      ],
    );
  }



  Widget _bigTotal(double total, ColorScheme scheme, {bool tight = false}) {
    // Tight: the total doubles as the way back to the breakdown, since the
    // subtotal/tax rows are hidden above it.
    if (tight) {
      return InkWell(
        onTap: () => setState(() => _summaryOpen = !_summaryOpen),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        child: _bigTotalBox(total, scheme),
      );            
    }
    return _bigTotalBox(total, scheme);
  }

  Widget _bigTotalBox(double total, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(
              'TOTAL',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
          ),
          Text(
            formatCurrency(total, widget.settings),
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: scheme.primary,
              letterSpacing: -0.4,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniActions(CartState cart, CartTotals totals, ColorScheme scheme, bool tight) {
    final hasCredit = (cart.customer?.storeCredit ?? 0) > 0;
    return Row(
      children: [
        Expanded(
          child: _miniBtn(
            scheme,
            icon: _showDiscount ? Icons.percent : Icons.discount_outlined,
            label: totals.discountAmount > 0
                ? 'Discount: ${formatCurrency(totals.discountAmount, widget.settings)}'
                : 'Add discount',
            active: totals.discountAmount > 0 || _showDiscount,
            // A discount that IS applied keeps its label even when tight — the
            // figure is the point, and hiding it would hide money.
            iconOnly: tight && totals.discountAmount <= 0,
            onTap: () => setState(() => _showDiscount = !_showDiscount),
          ),
        ),
        if (hasCredit) ...[
          const SizedBox(width: 5),
          Expanded(
            child: _miniBtn(
              scheme,
              icon: Icons.credit_score,
              label: totals.appliedStoreCredit > 0 ? 'Credit applied' : 'Use credit',
              active: totals.appliedStoreCredit > 0,
              iconOnly: tight && totals.appliedStoreCredit <= 0,
              onTap: () => ref.read(cartProvider.notifier).applyStoreCredit(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _miniBtn(ColorScheme scheme,
      {required IconData icon,
        required String label,
        required bool active,
        required VoidCallback onTap,
        bool iconOnly = false}) {
    return Tooltip(
      message: iconOnly ? label : '',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: active ? scheme.primary.withValues(alpha: 0.1) : null,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(
                color: active ? scheme.primary.withValues(alpha: 0.4) : scheme.outlineVariant),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 13, color: active ? scheme.primary : scheme.onSurfaceVariant),
              if (!iconOnly) ...[
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? scheme.primary : scheme.onSurface,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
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
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Discount value',
        prefixIcon: Icon(
          cart.discountType == DiscountType.amount ? Icons.attach_money : Icons.percent,
          size: 15,
        ),
        suffix: SegmentedButton<DiscountType>(
          showSelectedIcon: false,
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 8, vertical: 0)),
            textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 11)),
          ),
          segments: const [
            ButtonSegment(value: DiscountType.amount, label: Text('\$')),
            ButtonSegment(value: DiscountType.percentage, label: Text('%')),
          ],
          selected: {cart.discountType},
          onSelectionChanged: (set) {
            ref.read(cartProvider.notifier).setDiscount(
              double.tryParse(_discountCtrl.text) ?? 0,
              set.first,
            );
          },
        ),
      ),
      onChanged: (v) => ref.read(cartProvider.notifier).setDiscount(
        double.tryParse(v) ?? 0,
        cart.discountType,
      ),
    );
  }

  Widget _paymentMethods(List methods, String? selected, ColorScheme scheme, bool tight) {
    return Wrap(
      spacing: 5,
      runSpacing: 5,
      children: methods.asMap().entries.map<Widget>((entry) {
        final i = entry.key;
        final m = entry.value;
        final isSelected = selected == m.name;
        // The selected method keeps its name even when tight — that one label
        // is how the cashier confirms what they are taking.
        final showLabel = !tight || isSelected;
        // Matches the F2..F5 bindings in pos_screen.dart. Hidden when tight,
        // where the space is worth more than the hint.
        final shortcut = (!tight && i < 4) ? 'F${i + 2}' : null;
        return Tooltip(
          message: showLabel ? '' : m.name,
          child: InkWell(
            onTap: () => ref.read(cartProvider.notifier).setPaymentMethod(m.name),
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: EdgeInsets.symmetric(horizontal: tight ? 10 : 12, vertical: 8),
              decoration: BoxDecoration(
                color: isSelected ? scheme.primary : null,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(
                  color: isSelected ? scheme.primary : scheme.outlineVariant,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _iconForMethod(m.name),
                    size: 13,
                    color: isSelected ? Colors.white : scheme.onSurfaceVariant,
                  ),
                  if (showLabel) ...[
                    const SizedBox(width: 5),
                    Text(
                      m.name,
                      style: TextStyle(
                        color: isSelected ? Colors.white : scheme.onSurface,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (shortcut != null) ...[
                    const SizedBox(width: 5),
                    Text(
                      shortcut,
                      style: TextStyle(
                        color: (isSelected ? Colors.white : scheme.onSurfaceVariant)
                            .withValues(alpha: 0.7),
                        fontWeight: FontWeight.w700,
                        fontSize: 9,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  IconData _iconForMethod(String name) {
    final n = name.toLowerCase();
    if (n.contains('cash')) return Icons.payments_outlined;
    if (n.contains('card')) return Icons.credit_card_outlined;
    if (n.contains('mobile') || n.contains('mtn') || n.contains('airtel') || n.contains('lenco')) {
      return Icons.phone_iphone_outlined;
    }
    if (n.contains('bank') || n.contains('transfer')) return Icons.account_balance_outlined;
    return Icons.payment_outlined;
  }

  Widget _cashInput(
      ColorScheme scheme, double total, double changeDue, bool short, bool canCharge) {
    return Container(
      padding: const EdgeInsets.all(AppTokens.s2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: short ? scheme.error.withValues(alpha: 0.4) : scheme.outlineVariant,
        ),
      ),
      child: Column(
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
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: scheme.onSurface,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              border: InputBorder.none,
              focusedBorder: InputBorder.none,
              enabledBorder: InputBorder.none,
              labelText: 'Cash received',
              labelStyle: const TextStyle(fontSize: 12),
              prefixText: widget.settings.currencySymbol,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (v) => ref.read(cartProvider.notifier).setCashReceived(double.tryParse(v) ?? 0),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                short ? 'Short' : 'Change due',
                style: TextStyle(
                  color: short ? scheme.error : scheme.onSurfaceVariant,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                short
                    ? '-${formatCurrency(total - changeDue.clamp(0, double.infinity), widget.settings)}'
                    : formatCurrency(changeDue, widget.settings),
                style: TextStyle(
                  color: short ? scheme.error : AppTokens.brandSuccess,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          // Quick cash buttons
          const SizedBox(height: 8),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: _quickCashAmounts(total).map((amount) {
              return _quickCashChip(scheme, amount);
            }).toList(),
          ),
        ],
      ),
    );
  }

  List<double> _quickCashAmounts(double total) {
    final amounts = <double>{total.ceilToDouble()};
    final base = total.ceil();
    for (final step in [5, 10, 20, 50, 100, 200, 500]) {
      if (step >= base) amounts.add(step.toDouble());
      if (amounts.length >= 5) break;
    }
    final list = amounts.toList()..sort();
    return list.take(5).toList();
  }

  Widget _quickCashChip(ColorScheme scheme, double amount) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      onTap: () {
        _cashCtrl.text = amount.toStringAsFixed(amount.truncateToDouble() == amount ? 0 : 2);
        ref.read(cartProvider.notifier).setCashReceived(amount);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Text(
          formatCurrency(amount, widget.settings),
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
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
