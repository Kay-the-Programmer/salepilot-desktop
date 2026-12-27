/// How the shared stock sheets open on the till: as a dialog. The phone app
/// has its own file of this name, with a bottom sheet.
library;

import 'package:flutter/material.dart';

import '../../../shared/toast.dart';

Future<T?> showStockSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 760),
          child: Builder(builder: builder),
        ),
      ),
    );

/// Says something is done. The first line shows; the rest opens on a click.
void stockNote(BuildContext context, String text) => Toaster.of(context).show(text);
