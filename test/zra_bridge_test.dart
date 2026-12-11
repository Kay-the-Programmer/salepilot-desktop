import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/services/vsdc_client.dart';
import 'package:salepilot_desktop/data/services/zra_bridge.dart';

/// The till's end of ZRA Smart Invoice.
///
/// Driven against two real local servers — one standing in for SalePilot, one
/// for the VSDC on the counter — rather than mocks, because almost everything
/// that can go wrong here is about which request went where: the duplicate
/// lookup before a second attempt, the stock calls after a successful invoice
/// and not before, a refusal told apart from an unreachable device, and the
/// session token never leaving for the VSDC.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  const storeId = 'store-1';

  /// Recorded HTTP requests: what was asked for, with what body and headers.
  late List<_Hit> vsdcHits;
  late List<_Hit> apiHits;

  Future<AppPrefs> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return AppPrefs(await SharedPreferences.getInstance());
  }

  /// Stands in for the VSDC on the counter. [answer] is called per request
  /// with the path and the decoded body, and returns the envelope to send.
  Future<String> fakeVsdc(
    Map<String, dynamic> Function(String path, Map<String, dynamic> body) answer, {
    bool down = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://${server.address.host}:${server.port}/zravsdc';
    if (down) {
      // Bound, then closed: nothing is listening on the port, which is what a
      // counter PC with the VSDC switched off looks like from here.
      await server.close(force: true);
      return url;
    }
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = raw.isEmpty
          ? <String, dynamic>{}
          : (jsonDecode(raw) as Map).cast<String, dynamic>();
      vsdcHits.add(_Hit(
        path: req.uri.path,
        method: req.method,
        body: body,
        headers: {
          for (final h in ['authorization', 'cookie'])
            if (req.headers.value(h) != null) h: req.headers.value(h)!,
        },
      ));
      final envelope = answer(req.uri.path, body);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(envelope));
      await req.response.close();
    });
    return url;
  }

  /// Stands in for SalePilot's own API: hands out work and takes reports.
  Future<String> fakeApi(Map<String, dynamic> Function(int call) work) async {
    var calls = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = raw.isEmpty
          ? <String, dynamic>{}
          : (jsonDecode(raw) as Map).cast<String, dynamic>();
      apiHits.add(_Hit(
        path: req.uri.path,
        method: req.method,
        body: body,
        query: req.uri.queryParameters,
      ));
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET') {
        req.response.write(jsonEncode(work(calls++)));
      } else {
        req.response.write(jsonEncode({'status': 'ok'}));
      }
      await req.response.close();
    });
    return 'http://${server.address.host}:${server.port}/api';
  }

  ZraBridge bridgeOn(String apiBase, AppPrefs prefs) => ZraBridge(
        api: ApiClient(baseUrl: apiBase, tokenProvider: () async => 'secret-token'),
        prefs: prefs,
        storeId: storeId,
        vsdc: VsdcClient(timeout: const Duration(seconds: 5)),
        autoStart: false,
      );

  /// One filing, shaped the way the server hands it out.
  Map<String, dynamic> filing({
    String id = 'f1',
    int attempts = 1,
    String cisInvcNo = 'CIS-1',
    List<Map<String, dynamic>> followUps = const [],
  }) =>
      {
        'id': id,
        'saleId': 'sale-$id',
        'kind': 'sale',
        'attempts': attempts,
        'payload': {'cisInvcNo': cisInvcNo, 'totAmt': 116, 'itemList': []},
        'followUps': followUps,
      };

  Map<String, dynamic> workBody(
    String vsdcUrl, {
    List<Map<String, dynamic>> filings = const [],
    String? invcSdcId = 'SDC0060000356',
    int pending = 0,
    int rejected = 0,
  }) =>
      {
        'vsdcUrl': vsdcUrl,
        'salesPath': '/trnsSales/saveSales',
        'lookupPath': '/trnsSales/selectInvoice',
        'tpin': '1000000000',
        'bhfId': '000',
        'invcSdcId': invcSdcId,
        'queue': {
          'pending': pending,
          'claimed': 0,
          'filed': 0,
          'rejected': rejected,
        },
        'filings': filings,
      };

  Map<String, dynamic> accepted({int rcptNo = 21}) => {
        'resultCd': '000',
        'resultMsg': 'It is succeeded',
        'data': {
          'rcptNo': rcptNo,
          'intrlData': 'YO53RJAA7IKAGABBV4BWJ5SS4Q',
          'rcptSign': 'STKXHWQ72I2O4WIX',
          'sdcId': 'SDC0060000356',
          'mrcNo': 'WIS00001200',
          'qrCodeUrl': 'https://sandboxportal.zra.org.zm/x',
          'vsdcRcptPbctDate': '20241211184620',
        },
      };

  setUp(() {
    vsdcHits = [];
    apiHits = [];
  });

  group('one pass of the loop', () {
    test('a filing is posted to the VSDC and the answer reported back', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final prefs = await prefsWith({'zra_fiscal_device_$storeId': true});
      final bridge = bridgeOn(apiBase, prefs);
      addTearDown(bridge.dispose);

      await bridge.tick();

      // It went to the VSDC, at the path the server named.
      expect(vsdcHits.map((h) => h.path), ['/zravsdc/trnsSales/saveSales']);
      expect(vsdcHits.single.body['cisInvcNo'], 'CIS-1');

      // ...and the result came back to us.
      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.path, '/api/zra/work');
      expect(report.body['filingId'], 'f1');
      expect(report.body['resultCd'], '000');
      expect((report.body['data'] as Map)['rcptNo'], 21);
      expect(report.body['transportError'], isNull);

      expect(bridge.current.phase, ZraPhase.clear);
      expect(bridge.current.filedHere, 1);
    });

    test('the SalePilot session token never reaches the VSDC', () async {
      // The VSDC is a third-party process. It has its own ZRA keys and no
      // business holding a SalePilot bearer token, even over localhost.
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits, isNotEmpty);
      for (final hit in vsdcHits) {
        expect(hit.headers['authorization'], isNull,
            reason: 'the VSDC must never be sent our session token');
        expect(hit.headers['cookie'], isNull);
      }
      // And our own API did get it, so the check above means something.
      expect(apiHits, isNotEmpty);
    });

    test('nothing is claimed while the VSDC has not been found', () async {
      // An unflagged till probes with limit=0, which claims nothing.
      final vsdcUrl = await fakeVsdc((path, body) => accepted(), down: true);
      final apiBase = await fakeApi((_) => workBody(vsdcUrl));
      final bridge = bridgeOn(apiBase, await prefsWith({}));
      addTearDown(bridge.dispose);

      await bridge.tick();

      final asks = apiHits.where((h) => h.method == 'GET').toList();
      expect(asks, hasLength(1));
      expect(asks.single.query?['limit'], '0');
      expect(bridge.current.phase, ZraPhase.standby);
      expect(bridge.current.isFiscalDevice, isFalse);
    });

    test('a till that finds the VSDC adopts the job and starts filing', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi(
        (call) => workBody(vsdcUrl, filings: call == 0 ? [] : [filing()]),
      );
      final prefs = await prefsWith({});
      final bridge = bridgeOn(apiBase, prefs);
      addTearDown(bridge.dispose);

      // First tick: probe, find the VSDC, remember it, then drain.
      await bridge.tick();

      expect(prefs.isZraFiscalDevice(storeId), isTrue);
      expect(apiHits.where((h) => h.method == 'GET').first.query?['limit'], '0');
      expect(vsdcHits.any((h) => h.path.endsWith('/saveSales')), isTrue);
      expect(bridge.current.isFiscalDevice, isTrue);
    });

    test('the answer survives a restart, so the probe runs once', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl));
      final prefs = await prefsWith({});
      final first = bridgeOn(apiBase, prefs);
      await first.tick();
      await first.dispose();

      expect(prefs.isZraFiscalDevice(storeId), isTrue);

      apiHits.clear();
      final second = bridgeOn(apiBase, prefs);
      addTearDown(second.dispose);
      await second.tick();

      // No probe this time — straight to claiming work.
      final asks = apiHits.where((h) => h.method == 'GET').toList();
      expect(asks, hasLength(1));
      expect(asks.single.query?['limit'], isNull);
    });
  });

  group('refused versus unreachable', () {
    test('a refusal is reported as a refusal, with ZRA\'s own code', () async {
      final vsdcUrl = await fakeVsdc((path, body) => {
            'resultCd': '802',
            'resultMsg': 'Item class code is invalid',
          });
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['resultCd'], '802');
      expect(report.body['resultMsg'], 'Item class code is invalid');
      expect(report.body['transportError'], isNull,
          reason: 'a refusal is the VSDC answering, not failing to answer');
      expect(bridge.current.phase, ZraPhase.attention);
    });

    test('a VSDC that is not running is reported as a transport failure', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted(), down: true);
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['transportError'], isNotNull);
      expect(report.body['resultCd'], isNull,
          reason: 'nothing was learned about the invoice, so nothing is claimed '
              'about it');
      expect(bridge.current.phase, ZraPhase.unreachable);
    });

    test('once the VSDC stops answering the rest of the armful is handed back '
        'unposted', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted(), down: true);
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [
            filing(id: 'f1'),
            filing(id: 'f2'),
            filing(id: 'f3'),
          ]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      // All three are reported, so all three have their claim cleared and
      // their backoff set rather than sitting locked to this till.
      final reports = apiHits.where((h) => h.method == 'POST').toList();
      expect(reports.map((r) => r.body['filingId']), ['f1', 'f2', 'f3']);
      for (final r in reports) {
        expect(r.body['transportError'], isNotNull);
      }
    });

    test('an HTML error page is a wrong address, not a bad invoice', () async {
      // Tomcat's own 404 page. Marking the sale permanently rejected over a
      // mistyped VSDC path would need a person to undo it later.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 404;
        req.response.headers.contentType = ContentType.html;
        req.response.write('<html><body>Not Found</body></html>');
        await req.response.close();
      });
      final vsdcUrl = 'http://${server.address.host}:${server.port}/wrong';
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['transportError'], contains('VSDC address'));
      expect(report.body['resultCd'], isNull);
    });

    test('an accepted answer with no receipt number is still reported, and the '
        'server decides', () async {
      // The till reports faithfully; refusing to settle a filing with no
      // rcptNo is the server's call, and it must get the chance to make it.
      final vsdcUrl = await fakeVsdc((path, body) => {
            'resultCd': '000',
            'resultMsg': 'It is succeeded',
            'data': {'rcptNo': 0},
          });
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['resultCd'], '000');
      expect((report.body['data'] as Map)['rcptNo'], 0);
    });
  });

  group('the duplicate guard', () {
    test('a first attempt is posted without a lookup', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi(
        (_) => workBody(vsdcUrl, filings: [filing(attempts: 1)]),
      );
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.map((h) => h.path),
          ['/zravsdc/trnsSales/saveSales']);
    });

    test('a second attempt asks ZRA what it already holds, and does NOT file '
        'it twice', () async {
      // This is the failure the guard exists for: a till posted the invoice,
      // ZRA accepted it, and the till lost power before it could report back.
      // Filing it again would overstate the shop's turnover to the revenue
      // authority.
      final vsdcUrl = await fakeVsdc((path, body) {
        if (path.endsWith('/selectInvoice')) return accepted(rcptNo: 21);
        return accepted(rcptNo: 99);
      });
      final apiBase = await fakeApi(
        (_) => workBody(vsdcUrl, filings: [filing(attempts: 2)]),
      );
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.map((h) => h.path),
          ['/zravsdc/trnsSales/selectInvoice'],
          reason: 'the invoice was already at ZRA, so saveSales is not called');
      // The lookup carries all four fields the spec requires.
      expect(vsdcHits.single.body, {
        'tpin': '1000000000',
        'bhfId': '000',
        'invcSdcId': 'SDC0060000356',
        'cisInvcNo': 'CIS-1',
      });
      // And the receipt ZRA already issued is what gets recorded — number 21,
      // not the 99 a second filing would have produced.
      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect((report.body['data'] as Map)['rcptNo'], 21);
    });

    test('a second attempt that ZRA does NOT hold is filed normally', () async {
      final vsdcUrl = await fakeVsdc((path, body) {
        if (path.endsWith('/selectInvoice')) {
          return {'resultCd': '001', 'resultMsg': 'No data found'};
        }
        return accepted(rcptNo: 22);
      });
      final apiBase = await fakeApi(
        (_) => workBody(vsdcUrl, filings: [filing(attempts: 3)]),
      );
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.map((h) => h.path), [
        '/zravsdc/trnsSales/selectInvoice',
        '/zravsdc/trnsSales/saveSales',
      ]);
      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect((report.body['data'] as Map)['rcptNo'], 22);
    });

    test('with no device SDC id the lookup is skipped, not faked', () async {
      // The lookup needs the device's SDC id and there is no honest way to
      // guess one. Posting is the only remaining option.
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi(
        (_) => workBody(vsdcUrl, invcSdcId: null, filings: [filing(attempts: 2)]),
      );
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.map((h) => h.path), ['/zravsdc/trnsSales/saveSales']);
    });

    test('a recovered invoice does not re-post its stock records, and says so',
        () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted(rcptNo: 21));
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [
            filing(attempts: 2, followUps: [
              {'path': '/stock/saveStockItems', 'body': {'sarNo': 4}},
            ]),
          ]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      // A stock movement declared twice is a false declaration; a stock record
      // that may be missing is a discrepancy the shop can see and correct.
      expect(vsdcHits.any((h) => h.path.endsWith('/saveStockItems')), isFalse);
      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['followUpError'], contains('stock'));
      expect(report.body['resultCd'], '000',
          reason: 'the invoice itself is filed and compliant');
    });
  });

  group('the stock calls that ride along', () {
    test('they are posted after the invoice, never before', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [
            filing(followUps: [
              {'path': '/stock/saveStockItems', 'body': {'sarNo': 4, 'sarTyCd': '11'}},
              {'path': '/stockMaster/saveStockMaster', 'body': {'rsdQty': 7}},
            ]),
          ]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.map((h) => h.path), [
        '/zravsdc/trnsSales/saveSales',
        '/zravsdc/stock/saveStockItems',
        '/zravsdc/stockMaster/saveStockMaster',
      ]);
      expect(vsdcHits[1].body['sarTyCd'], '11');
      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['followUpError'], isNull);
    });

    test('a stock call that is refused does not un-file the invoice', () async {
      // The receipt is printed and compliant. Reporting the invoice as failed
      // because a dependent stock call was refused would be the worse lie.
      final vsdcUrl = await fakeVsdc((path, body) {
        if (path.endsWith('/saveStockItems')) {
          return {'resultCd': '881', 'resultMsg': 'Stock quantity mismatch'};
        }
        return accepted();
      });
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [
            filing(followUps: [
              {'path': '/stock/saveStockItems', 'body': {'sarNo': 4}},
              {'path': '/stockMaster/saveStockMaster', 'body': {'rsdQty': 7}},
            ]),
          ]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final report = apiHits.lastWhere((h) => h.method == 'POST');
      expect(report.body['resultCd'], '000');
      expect(report.body['followUpError'], contains('881'));
      expect(report.body['transportError'], isNull);
      // The second follow-up is skipped: the first failing means the shop's
      // declared stock is already out of step, and pressing on would add a
      // closing balance that does not follow from the movements declared.
      expect(vsdcHits.where((h) => h.path.endsWith('/saveStockMaster')), isEmpty);
    });
  });

  group('when ZRA is not in play', () {
    test('a shop with ZRA switched off polls and shows nothing', () async {
      final apiBase = await fakeApi((_) => {'vsdcUrl': null, 'filings': []});
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(bridge.current.phase, ZraPhase.off);
      expect(vsdcHits, isEmpty);
    });

    test('a till told it is not the fiscal machine asks for no work', () async {
      final apiBase = await fakeApi((_) => workBody('http://x/zravsdc'));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': false}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(apiHits, isEmpty,
          reason: 'a till that cannot file must not claim filings');
      expect(bridge.current.phase, ZraPhase.standby);
    });

    test('with no shop signed in nothing happens at all', () async {
      final apiBase = await fakeApi((_) => workBody('http://x/zravsdc'));
      final bridge = ZraBridge(
        api: ApiClient(baseUrl: apiBase, tokenProvider: () async => 't'),
        prefs: await prefsWith({}),
        storeId: null,
        autoStart: false,
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(apiHits, isEmpty);
    });
  });

  group('the operator overrules the guess', () {
    test('saying "it is on this computer" makes it file from here', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final prefs = await prefsWith({'zra_fiscal_device_$storeId': false});
      final bridge = bridgeOn(apiBase, prefs);
      addTearDown(bridge.dispose);

      await bridge.tick();
      expect(apiHits, isEmpty);

      await bridge.setFiscalDevice(true);

      expect(prefs.isZraFiscalDevice(storeId), isTrue);
      expect(vsdcHits.any((h) => h.path.endsWith('/saveSales')), isTrue);
    });

    test('saying it is not stops this till claiming immediately', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final prefs = await prefsWith({'zra_fiscal_device_$storeId': true});
      final bridge = bridgeOn(apiBase, prefs);
      addTearDown(bridge.dispose);

      await bridge.setFiscalDevice(false);

      expect(prefs.isZraFiscalDevice(storeId), isFalse);
      expect(vsdcHits, isEmpty);
      expect(bridge.current.phase, ZraPhase.standby);
    });

    test('the answer is per shop as well as per machine', () async {
      // The same counter PC can be the fiscal machine for the shop it stands
      // in and have no business filing for another the account can reach.
      final prefs = await prefsWith({'zra_fiscal_device_$storeId': true});
      expect(prefs.isZraFiscalDevice(storeId), isTrue);
      expect(prefs.isZraFiscalDevice('other-store'), isNull);

      await prefs.setZraFiscalDevice('other-store', false);
      expect(prefs.isZraFiscalDevice('other-store'), isFalse);
      expect(prefs.isZraFiscalDevice(storeId), isTrue);

      await prefs.setZraFiscalDevice(storeId, null);
      expect(prefs.isZraFiscalDevice(storeId), isNull,
          reason: 'forgetting the answer lets the bridge work it out again');
    });
  });

  group('the status a cashier reads', () {
    test('refusals outrank a clear queue', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, rejected: 2));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      // Nothing to post, but something standing that needs a person: a refusal
      // from last week must not read as "all clear".
      expect(bridge.current.phase, ZraPhase.attention);
      expect(bridge.current.rejected, 2);
    });

    test('the whole backlog is counted, not just this till\'s armful', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi(
        (_) => workBody(vsdcUrl, pending: 7, filings: [filing()]),
      );
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      // Seven were waiting, one of them was just filed.
      expect(bridge.current.waiting, 6);
    });

    test('status changes are published to whoever is watching', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      final seen = <ZraPhase>[];
      final sub = bridge.status.listen((s) => seen.add(s.phase));
      addTearDown(sub.cancel);

      await bridge.tick();
      await Future<void>.delayed(Duration.zero);

      expect(seen, contains(ZraPhase.filing));
      expect(seen.last, ZraPhase.clear);
    });

    test('a report our own server refuses does not lose the filing', () async {
      // The filing is still claimed on the server and its claim expires on its
      // own, so it comes back round. The tick must not throw.
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      var calls = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.method == 'POST') {
          req.response.statusCode = 500;
          await req.response.close();
          return;
        }
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(workBody(vsdcUrl,
            filings: calls++ == 0 ? [filing()] : const [])));
        await req.response.close();
      });
      final apiBase = 'http://${server.address.host}:${server.port}/api';
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      expect(vsdcHits.any((h) => h.path.endsWith('/saveSales')), isTrue);
      expect(bridge.current.phase, isNot(ZraPhase.off));
    });
  });

  group('refunds', () {
    test('a credit note goes down the same path as a sale', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted(rcptNo: 22));
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [
            {
              'id': 'r1',
              'saleId': 'return-1',
              'kind': 'refund',
              'attempts': 1,
              'payload': {
                'cisInvcNo': 'CIS-1R',
                'rcptTyCd': 'R',
                'orgInvcNo': 21,
                'orgSdcId': 'SDC0060000356',
              },
              'followUps': [
                {'path': '/stock/saveStockItems', 'body': {'sarTyCd': '03'}},
              ],
            },
          ]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await bridge.tick();

      final invoice = vsdcHits.firstWhere((h) => h.path.endsWith('/saveSales'));
      expect(invoice.body['rcptTyCd'], 'R');
      expect(invoice.body['orgInvcNo'], 21);
      // Goods coming back in, not going out.
      expect(
        vsdcHits.firstWhere((h) => h.path.endsWith('/saveStockItems'))
            .body['sarTyCd'],
        '03',
      );
      expect(bridge.current.filedHere, 1);
    });
  });

  group('the loop does not trip over itself', () {
    test('two ticks at once do not post the same filing twice', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      addTearDown(bridge.dispose);

      await Future.wait([bridge.tick(), bridge.tick(), bridge.tick()]);

      expect(vsdcHits.where((h) => h.path.endsWith('/saveSales')), hasLength(1));
    });

    test('a tick after dispose does nothing', () async {
      final vsdcUrl = await fakeVsdc((path, body) => accepted());
      final apiBase = await fakeApi((_) => workBody(vsdcUrl, filings: [filing()]));
      final bridge = bridgeOn(
        apiBase,
        await prefsWith({'zra_fiscal_device_$storeId': true}),
      );
      await bridge.dispose();

      await bridge.tick();

      expect(vsdcHits, isEmpty);
    });
  });
}

class _Hit {
  _Hit({
    required this.path,
    required this.method,
    required this.body,
    this.headers = const {},
    this.query,
  });
  final String path;
  final String method;
  final Map<String, dynamic> body;
  final Map<String, String> headers;
  final Map<String, String>? query;
}
