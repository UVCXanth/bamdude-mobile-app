import 'language.dart';

// Fields used by GET /printers/{id}/waiting-print and POST /clear-plate.
typedef Part = ({int id, String name, int quantity, int defective});

class PlateClearResult {
  const PlateClearResult({this.refusedPositions = 0, this.alreadyUsed = 0});

  factory PlateClearResult.fromJson(Map<String, dynamic> data) =>
      PlateClearResult(
        refusedPositions: data['ledger_refused_parts'] as int? ?? 0,
        alreadyUsed: data['defects_already_used'] as int? ?? 0,
      );

  // These counters have different units and can overlap.
  final int refusedPositions;
  final int alreadyUsed;

  bool get hasWarning => refusedPositions > 0 || alreadyUsed > 0;
  String get warning => [
    if (alreadyUsed > 0) tr.msgDefectsAlreadyUsed(alreadyUsed.toString()),
    if (refusedPositions > 0)
      tr.msgCheckInventoryManuallyUnadjustedItems(refusedPositions.toString()),
  ].join();
}

class WaitingPrint {
  factory WaitingPrint.fromJson(Map<String, dynamic> data) {
    final parts = [
      for (final p in data['parts'] as List)
        (
          id: p['id'] as int,
          name: p['name'] as String,
          quantity: p['quantity'] as int,
          defective: p['defective'] as int? ?? 0,
        ),
    ];
    final print = WaitingPrint(
      archiveId: data['archive_id'] as int,
      gateToken: data['gate_token'] as String?,
      name: data['print_name'] as String? ?? tr.msgPrinting225,
      quantity: data['quantity'] as int,
      defectiveCount: data['defective_count'] as int,
      unchecked: data['outcome_unchecked'] == true,
      status: data['status'] as String,
      calibration: data['calibration'] as bool? ?? false,
      orderOpen: data['repeat_order_open'] as bool?,
      orderCode: data['repeat_order_code'] as String?,
      parts: parts,
    );
    if (print.archiveId <= 0 ||
        print.quantity < 0 ||
        print.gateToken == '' ||
        parts.map((p) => p.id).toSet().length != parts.length) {
      throw const FormatException('Invalid waiting print');
    }
    return print;
  }
  bool matches(WaitingPrint other) =>
      archiveId == other.archiveId &&
      gateToken == other.gateToken &&
      status == other.status &&
      orderOpen == other.orderOpen &&
      orderCode == other.orderCode &&
      unchecked == other.unchecked &&
      quantity == other.quantity &&
      calibration == other.calibration &&
      defectiveCount == other.defectiveCount &&
      parts.length == other.parts.length &&
      parts.indexed.every((e) => e.$2 == other.parts[e.$1]);
  const WaitingPrint({
    required this.archiveId,
    required this.name,
    required this.quantity,
    required this.unchecked,
    this.gateToken,
    this.parts = const [],
    this.defectiveCount = 0,
    this.calibration = false,
    this.orderOpen,
    this.orderCode,
    this.status = 'completed',
  });
  final int archiveId, quantity, defectiveCount;
  final String name, status;
  final String? gateToken;
  final bool? orderOpen;
  final String? orderCode;
  bool get repeatable =>
      gateToken != null &&
      !calibration &&
      orderOpen != false &&
      (orderCode == null || orderOpen == true);
  final bool unchecked, calibration;
  final List<Part> parts;

  bool get canGrade =>
      unchecked && !calibration && status == 'completed' && quantity > 0;
  List<int> get initial =>
      parts.isEmpty ? [defectiveCount] : [for (final p in parts) p.defective];
  int limit(int i) => parts.isEmpty ? quantity : parts[i].quantity;

  // null = release only. Explicit zeroes record an inspection without defects.
  Map<String, Object> answer(List<int>? counts) {
    if (counts != null) {
      if (!canGrade || counts.length != initial.length) {
        throw ArgumentError('This assessment does not match the waiting print');
      }
      for (var i = 0; i < counts.length; i++) {
        RangeError.checkValueInInterval(counts[i], 0, limit(i));
      }
    }
    return {
      'expected_archive_id': archiveId,
      'expected_gate_token': ?gateToken,
      if (counts != null)
        'defects': parts.isEmpty
            ? {'defective_count': counts.single}
            : {
                'parts': [
                  for (var i = 0; i < parts.length; i++)
                    {'id': parts[i].id, 'defective': counts[i]},
                ],
              },
    };
  }
}

Map<String, WaitingPrint> get demoPlates => {
  'A1Mini-4': WaitingPrint(
    archiveId: 104,
    gateToken: 'demo-4',
    name: tr.msgEnclosureSet,
    quantity: 12,
    unchecked: true,
    parts: [
      (id: 1, name: tr.msgHousing, quantity: 8, defective: 0),
      (id: 2, name: tr.msgLid, quantity: 4, defective: 0),
    ],
  ),
  'P1S-1': WaitingPrint(
    archiveId: 113,
    gateToken: 'demo-13',
    name: tr.msgBushing,
    quantity: 6,
    unchecked: true,
  ),
};
