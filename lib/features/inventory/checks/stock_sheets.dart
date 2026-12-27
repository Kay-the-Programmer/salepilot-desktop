/// Opening the cost and stock sheets, and saying what came of them. The same
/// file in both Flutter apps.
library;

import 'package:flutter/material.dart';

import '../../../core/stock/product_checks.dart';
import 'cost_forms.dart';
import 'fix_issues.dart';
import 'past_sales.dart';
import 'sheet_host.dart';
import 'sheet_parts.dart';
import 'stock_desk.dart';
import 'stock_form.dart';

const _savedHere =
    'Saved on this device\nIt goes to your shop when you are back online.';

/// Stock came in, went out or was counted. True when something was saved.
Future<bool> openStockSheet(
  BuildContext context,
  StockDesk desk,
  CheckItem item, {
  StockDirection direction = StockDirection.inward,
}) async {
  final moved = await showStockSheet<StockMoved>(
    context,
    (sheet) => StockForm(
      item: item,
      desk: desk,
      direction: direction,
      onChangeCost: (now) => openCostSheet(sheet, desk, now),
      onDone: (moved) => Navigator.of(sheet).pop(moved),
    ),
  );
  if (moved == null) return false;
  if (context.mounted) {
    stockNote(
      context,
      moved.offline
          ? _savedHere
          : '${countText(moved.stock, kg: item.kg)} in stock\n${item.name}',
    );
  }
  return true;
}

/// Change what one costs. Answers with the product as it is now, or null when
/// nothing changed.
Future<CheckItem?> openCostSheet(
  BuildContext context,
  StockDesk desk,
  CheckItem item, {
  bool costIsCrate = false,
}) async {
  final saved = await showStockSheet<({CheckItem item, bool offline})>(
    context,
    (sheet) => CostForm(
      item: item,
      desk: desk,
      costIsCrate: costIsCrate,
      onSave: (patch) async {
        final offline = await desk.save(item, patch);
        desk.refresh();
        if (sheet.mounted) {
          Navigator.of(
            sheet,
          ).pop((item: patch.applyTo(item), offline: offline));
        }
      },
      frame: (_, face) => SheetFrame(
        title: 'Change the cost',
        subtitle: item.name,
        busy: face.saving,
        second: 'Cancel',
        action: saveLabel(face.waiting, 'Save'),
        onAction: face.submit,
        body: face.body,
      ),
    ),
  );
  if (saved == null || !context.mounted) return saved?.item;
  if (saved.offline) {
    stockNote(context, _savedHere);
  } else {
    await costChanged(context, desk, item, saved.item.cost);
  }
  return saved.item;
}

/// Call after a cost was saved on the server: asks about past sales when some
/// were rung up at the old one.
Future<void> costChanged(
  BuildContext context,
  StockDesk desk,
  CheckItem before,
  double cost,
) async {
  if (cost <= 0 || (before.cost - cost).abs() <= 0.004) return;
  await askAboutPastSales(context, desk, before.id, before.cost);
}

/// Go through the problems one by one.
Future<void> openFixRun(
  BuildContext context,
  StockDesk desk, {
  String? startAt,
}) async {
  final end = await showStockSheet<FixRunResult>(
    context,
    (_) => FixIssuesRun(desk: desk, startAt: startAt),
  );
  desk.refresh();
  if (end == null || !context.mounted) return;
  if (end.offline) {
    stockNote(context, _savedHere);
  } else if (end.fixed > 0) {
    stockNote(
      context,
      end.left > 0
          ? 'Saved\n${end.left} more to look at when you are ready.'
          : 'Saved, nothing left to fix',
    );
  }
}
