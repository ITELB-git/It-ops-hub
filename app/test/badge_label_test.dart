import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/features/employees/badge_label.dart';
import 'package:it_ops_hub/features/employees/domain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final a = Employee(id: '7f1c2d3e-0000-4000-8000-000000000001', code: 'EMP-03', name: 'موظف تجريبي', department: 'المالية', branch: 'HQ');
  final b = Employee(id: '7f1c2d3e-0000-4000-8000-000000000002', name: 'موظف بلا رقم', branch: 'HQ');

  test('a scanned label finds its employee: QR, Code 128 or typed code', () {
    expect(employeeFromScan([a, b], employeeQrData(a)), a);
    expect(employeeFromScan([a, b], employeeQrData(b)), b);
    expect(employeeFromScan([a, b], 'EMP-03'), a);
    expect(employeeFromScan([a, b], ' emp03 '), a);
    expect(employeeFromScan([a, b], 'EMP-99'), isNull);
    expect(employeeFromScan([a, b], ''), isNull);
  });

  test('label PDF in every size', () async {
    OrgData.attach(SqliteLocalStore.memory());
    for (final s in LabelSize.values) {
      final pdf = await buildEmployeeLabelPdf(s == LabelSize.small ? b : a, size: s);
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      final out = Platform.environment['LABEL_PDF_OUT'];
      if (out != null) File('$out-${s.name}.pdf').writeAsBytesSync(pdf);
    }
  });
}
