import '../api/api_client.dart';

/// What a ZRA-compliant receipt prints: GET /api/zra/receipt/:saleId.
/// Mirrors `ZraReceipt` in the web app's utils/receiptEscPos.ts.
class ZraReceipt {
  const ZraReceipt({
    required this.status,
    this.rcptNo,
    this.sdcId,
    this.mrcNo,
    this.intrlData,
    this.rcptSign,
    this.qrCodeUrl,
    this.vsdcDate,
  });

  factory ZraReceipt.fromJson(Map<String, dynamic> j) {
    String? s(String k) {
      final v = j[k];
      return v == null || '$v'.isEmpty ? null : '$v';
    }

    return ZraReceipt(
      status: s('status') ?? 'pending',
      rcptNo: s('rcptNo'),
      sdcId: s('sdcId'),
      mrcNo: s('mrcNo'),
      intrlData: s('intrlData'),
      rcptSign: s('rcptSign'),
      qrCodeUrl: s('qrCodeUrl'),
      vsdcDate: s('vsdcDate'),
    );
  }

  final String status;
  final String? rcptNo;
  final String? sdcId;
  final String? mrcNo;
  final String? intrlData;
  final String? rcptSign;
  final String? qrCodeUrl;
  final String? vsdcDate;

  bool get isFiled => status == 'filed' && (rcptNo ?? '').isNotEmpty && rcptNo != '0';
}

/// The sale's ZRA details, or null when it has no filing (the shop does not
/// file, or the till is offline). A fresh sale is usually still with the
/// VSDC, so this waits up to [wait] for the number; past that it returns the
/// pending filing and the receipt says the number is to follow.
Future<ZraReceipt?> fetchZraReceipt(
  ApiClient api,
  String saleId, {
  Duration wait = const Duration(seconds: 4),
}) async {
  final deadline = DateTime.now().add(wait);
  while (true) {
    ZraReceipt? found;
    try {
      final res = await api.get('/zra/receipt/${Uri.encodeComponent(saleId)}');
      found = res is Map ? ZraReceipt.fromJson(Map<String, dynamic>.from(res)) : null;
    } catch (_) {
      return null; // 404 / 402 / offline: print as before
    }
    if (found == null ||
        found.isFiled ||
        found.status == 'rejected' ||
        DateTime.now().isAfter(deadline)) {
      return found;
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }
}
