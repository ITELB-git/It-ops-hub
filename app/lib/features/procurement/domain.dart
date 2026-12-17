import 'package:flutter/material.dart';

import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

enum RequestType {
  newDevice('new_device', 'جهاز جديد', Icons.add_box_outlined),
  replacement('replacement', 'استبدال جهاز', Icons.published_with_changes),
  upgrade('upgrade', 'ترقية (رام / تخزين...)', Icons.memory),
  accessory('accessory', 'ملحق (شاحن، ماوس، شاشة...)', Icons.cable),
  phone('phone', 'هاتف أو شريحة', Icons.smartphone),
  emailAccount('email_account', 'بريد إلكتروني', Icons.alternate_email),
  systemAccount('system_account', 'حساب مستخدم في نظام (Odoo / SAP...)', Icons.manage_accounts_outlined),
  software('software', 'برنامج أو ترخيص', Icons.apps),
  other('other', 'أخرى', Icons.more_horiz);

  const RequestType(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static RequestType parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => other);

  /// Requests for an account rather than a thing to buy.
  bool get isAccount => this == emailAccount || this == systemAccount;

  /// The usual way such a request is met (IT can change it per request).
  Fulfilment get usual => isAccount ? Fulfilment.action : Fulfilment.purchase;
}

/// How a request is met: bought from a vendor, or done by IT (an account, a device from stock...).
enum Fulfilment {
  purchase('purchase', 'شراء', Icons.shopping_cart_outlined),
  action('action', 'إجراء', Icons.build_circle_outlined);

  const Fulfilment(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static Fulfilment? parse(String? v) => values.where((e) => e.db == v).firstOrNull;
}

/// Is the request backed by the paper form signed by HR?
enum HrVerification {
  missing('missing', 'بدون ورقة موقعة', AppColors.muted, Icons.description_outlined),
  pending('pending', 'الورقة مرفوعة — بانتظار مطابقة التوقيع', AppColors.amber, Icons.pending_actions_outlined),
  verified('verified', 'طلب موثق', AppColors.emerald, Icons.verified_rounded),
  rejected('rejected', 'غير موثق — التوقيع غير مطابق', AppColors.rose, Icons.gpp_bad_outlined);

  const HrVerification(this.db, this.label, this.color, this.icon);
  final String db;
  final String label;
  final Color color;
  final IconData icon;
  String get short => switch (this) {
    verified => 'موثق',
    pending => 'بانتظار المطابقة',
    _ => 'غير موثق',
  };
  static HrVerification parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => missing);
}

/// A reference signature (e.g. the HR manager's) that signed request forms are compared with.
class RequestSigner {
  const RequestSigner({required this.id, required this.name, this.title = '', this.signatureKey, this.sha256});
  final String id;
  final String name;
  final String title;
  final String? signatureKey;
  final String? sha256;

  factory RequestSigner.fromJson(Map<String, dynamic> j) => RequestSigner(
    id: s(j, 'id'),
    name: s(j, 'name'),
    title: s(j, 'title'),
    signatureKey: sn(j, 'signature_key'),
    sha256: sn(j, 'sha256'),
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'title': title, 'signature_key': signatureKey, 'sha256': sha256};
}

enum RequestStatus {
  submitted('submitted', 'جديد بانتظار القرار', AppColors.amber),
  approved('approved', 'موافق عليه', AppColors.sky),
  rejected('rejected', 'مرفوض', AppColors.rose),
  purchasing('purchasing', 'قيد الشراء', AppColors.navy2),
  ordered('ordered', 'تم طلب الشراء', AppColors.violet),
  ready('ready', 'وصل، بانتظار التسليم', AppColors.cyan),
  fulfilled('fulfilled', 'تم التسليم', AppColors.emerald),
  cancelled('cancelled', 'ملغى', AppColors.muted);

  const RequestStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  bool get isOpen => this != rejected && this != fulfilled && this != cancelled;

  /// Approved and not yet on a purchase order (a vendor may be talking to us).
  bool get toBuy => this == approved || this == purchasing;
  static RequestStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => submitted);
}

const requestPriorities = {'low': 'منخفضة', 'medium': 'متوسطة', 'high': 'عالية', 'critical': 'عاجلة'};
const requestChannels = {'it_app': 'سجّله فريق IT', 'staff_app': 'تطبيق الموظفين', 'whatsapp': 'واتساب', 'email': 'بريد'};

/// Something an employee asked IT for (server `it_requests`).
class ItRequest implements Entity {
  ItRequest({
    required this.id,
    this.number,
    required this.employeeId,
    required this.branch,
    this.type = RequestType.newDevice,
    this.category,
    required this.title,
    this.details = '',
    this.quantity = 1,
    this.priority = 'medium',
    this.status = RequestStatus.submitted,
    this.channel = 'it_app',
    this.decisionNotes,
    this.decidedAt,
    this.purchaseId,
    this.fulfilledAssetId,
    this.fulfilledAt,
    this.targetSystem,
    this.fulfilment,
    this.vendorId,
    this.actionNotes,
    this.hrFormKey,
    this.hrFormSha256,
    this.hrFormMime,
    this.hrVerification = HrVerification.missing,
    this.hrSigner,
    this.hrVerifiedAt,
    this.hrVerificationNotes,
    required this.createdAt,
  });

  @override
  final String id;
  final String? number;
  final String employeeId;
  final String branch;
  final RequestType type;
  final String? category; // asset_category code
  final String title;
  final String details;
  final int quantity;
  final String priority;
  final RequestStatus status;
  final String channel;
  final String? decisionNotes;
  final DateTime? decidedAt;
  final String? purchaseId;
  final String? fulfilledAssetId;
  final DateTime? fulfilledAt;
  final String? targetSystem; // lookup business_system code
  final Fulfilment? fulfilment; // purchase or action
  final String? vendorId; // registered vendor chosen for a purchase
  final String? actionNotes; // what IT did, for an action
  final String? hrFormKey;
  final String? hrFormSha256;
  final String? hrFormMime;
  final HrVerification hrVerification;
  final String? hrSigner;
  final DateTime? hrVerifiedAt;
  final String? hrVerificationNotes;
  final DateTime createdAt;

  bool get documented => hrVerification == HrVerification.verified;
  String get systemLabel => targetSystem == null ? '' : OrgData.label('business_system', targetSystem!);

  String get code => number ?? 'REQ-${id.substring(0, 6).toUpperCase()}';
  String get categoryLabel => category == null ? '' : OrgData.label('asset_category', category!);
  int get ageDays => DateTime.now().difference(createdAt).inDays;

  ItRequest copyWith({
    String? number,
    RequestStatus? status,
    String? decisionNotes,
    DateTime? decidedAt,
    String? purchaseId,
    String? fulfilledAssetId,
    DateTime? fulfilledAt,
    Fulfilment? fulfilment,
    String? vendorId,
    String? actionNotes,
    String? hrFormKey,
    String? hrFormSha256,
    String? hrFormMime,
    HrVerification? hrVerification,
    String? hrSigner,
    DateTime? hrVerifiedAt,
    String? hrVerificationNotes,
    bool clearPurchase = false,
  }) => ItRequest(
    id: id,
    number: number ?? this.number,
    employeeId: employeeId,
    branch: branch,
    type: type,
    category: category,
    title: title,
    details: details,
    quantity: quantity,
    priority: priority,
    status: status ?? this.status,
    channel: channel,
    decisionNotes: decisionNotes ?? this.decisionNotes,
    decidedAt: decidedAt ?? this.decidedAt,
    purchaseId: clearPurchase ? null : (purchaseId ?? this.purchaseId),
    fulfilledAssetId: fulfilledAssetId ?? this.fulfilledAssetId,
    fulfilledAt: fulfilledAt ?? this.fulfilledAt,
    targetSystem: targetSystem,
    fulfilment: fulfilment ?? this.fulfilment,
    vendorId: vendorId ?? this.vendorId,
    actionNotes: actionNotes ?? this.actionNotes,
    hrFormKey: hrFormKey ?? this.hrFormKey,
    hrFormSha256: hrFormSha256 ?? this.hrFormSha256,
    hrFormMime: hrFormMime ?? this.hrFormMime,
    hrVerification: hrVerification ?? this.hrVerification,
    hrSigner: hrSigner ?? this.hrSigner,
    hrVerifiedAt: hrVerifiedAt ?? this.hrVerifiedAt,
    hrVerificationNotes: hrVerificationNotes ?? this.hrVerificationNotes,
    createdAt: createdAt,
  );

  factory ItRequest.fromJson(Map<String, dynamic> j) => ItRequest(
    id: s(j, 'id'),
    number: sn(j, 'request_number'),
    employeeId: s(j, 'employee_id'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    type: RequestType.parse(sn(j, 'request_type')),
    category: sn(j, 'item_category'),
    title: s(j, 'title'),
    details: s(j, 'details'),
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    priority: s(j, 'priority', 'medium'),
    status: RequestStatus.parse(sn(j, 'status')),
    channel: s(j, 'source_channel', 'it_app'),
    decisionNotes: sn(j, 'decision_notes'),
    decidedAt: dt(j, 'decided_at'),
    purchaseId: sn(j, 'purchase_id'),
    fulfilledAssetId: sn(j, 'fulfilled_asset_id'),
    fulfilledAt: dt(j, 'fulfilled_at'),
    targetSystem: sn(j, 'target_system'),
    fulfilment: Fulfilment.parse(sn(j, 'fulfilment')),
    vendorId: sn(j, 'vendor_id'),
    actionNotes: sn(j, 'action_notes'),
    hrFormKey: sn(j, 'hr_form_key'),
    hrFormSha256: sn(j, 'hr_form_sha256'),
    hrFormMime: sn(j, 'hr_form_mime'),
    hrVerification: HrVerification.parse(sn(j, 'hr_verification')),
    hrSigner: sn(j, 'hr_signer'),
    hrVerifiedAt: dt(j, 'hr_verified_at'),
    hrVerificationNotes: sn(j, 'hr_verification_notes'),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    if (number != null) 'request_number': number,
    'employee_id': employeeId,
    'site_id': OrgData.siteIdOf(branch),
    'request_type': type.db,
    'item_category': category,
    'title': title,
    'details': details.isEmpty ? null : details,
    'quantity': quantity,
    'priority': priority,
    'status': status.db,
    'source_channel': channel,
    'decision_notes': decisionNotes,
    'purchase_id': purchaseId,
    'fulfilled_asset_id': fulfilledAssetId,
    'fulfilled_at': fulfilledAt?.toUtc().toIso8601String(),
    'target_system': type == RequestType.systemAccount ? targetSystem : null,
    'fulfilment': fulfilment?.db,
    'vendor_id': vendorId,
    'action_notes': actionNotes,
    'hr_form_key': hrFormKey,
    'hr_form_sha256': hrFormSha256,
    'hr_form_mime': hrFormMime,
    'hr_verification': hrVerification.db,
    'hr_signer': hrSigner,
    'hr_verified_at': hrVerifiedAt?.toUtc().toIso8601String(),
    'hr_verification_notes': hrVerificationNotes,
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}

enum PurchaseStatus {
  draft('draft', 'مسودة', AppColors.muted),
  pending('pending_approval', 'بانتظار الاعتماد', AppColors.amber),
  approved('approved', 'معتمد', AppColors.sky),
  ordered('ordered', 'تم الطلب من المورد', AppColors.violet),
  received('received', 'تم الاستلام', AppColors.emerald),
  cancelled('cancelled', 'ملغى', AppColors.rose);

  const PurchaseStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  bool get isOpen => this != received && this != cancelled;
  static PurchaseStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => draft);
}

/// One line of a purchase order.
class PurchaseItem {
  const PurchaseItem({
    required this.description,
    this.category,
    this.quantity = 1,
    this.unitPrice = 0,
    this.requestId,
    this.received = false,
    this.hw = const {},
    this.receivedQty,
    this.serials = const [],
  });

  final String description;
  final String? category; // asset_category: received lines become stock devices
  final int quantity;
  final double unitPrice;
  final String? requestId;
  final bool received;
  final Map<String, String> hw; // specs for devices created on receipt

  /// Quantity actually received (null: not received yet).
  final int? receivedQty;

  /// Serial numbers / IMEIs recorded at receipt (from the invoice or typed).
  final List<String> serials;

  double get total => quantity * unitPrice;

  PurchaseItem copyWith({bool? received, int? receivedQty, List<String>? serials}) => PurchaseItem(
    description: description,
    category: category,
    quantity: quantity,
    unitPrice: unitPrice,
    requestId: requestId,
    received: received ?? this.received,
    hw: hw,
    receivedQty: receivedQty ?? this.receivedQty,
    serials: serials ?? this.serials,
  );

  factory PurchaseItem.fromJson(Map<String, dynamic> j) => PurchaseItem(
    description: s(j, 'description'),
    category: sn(j, 'category'),
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    unitPrice: (j['unit_price'] as num?)?.toDouble() ?? 0,
    requestId: sn(j, 'request_id'),
    received: j['received'] == true,
    hw: {for (final e in ((j['hw'] ?? const {}) as Map).entries) '${e.key}': '${e.value}'},
    receivedQty: (j['received_qty'] as num?)?.toInt(),
    serials: [for (final x in (j['serials'] as List?) ?? const []) '$x'],
  );

  Map<String, dynamic> toJson() => {
    'description': description,
    if (category != null) 'category': category,
    'quantity': quantity,
    'unit_price': unitPrice,
    if (requestId != null) 'request_id': requestId,
    'received': received,
    if (hw.isNotEmpty) 'hw': hw,
    if (receivedQty != null) 'received_qty': receivedQty,
    if (serials.isNotEmpty) 'serials': serials,
  };
}

/// A purchase order made by the IT department (server `purchases`).
class Purchase implements Entity {
  Purchase({
    required this.id,
    this.number,
    required this.title,
    this.vendor = '',
    this.vendorId,
    required this.branch,
    this.status = PurchaseStatus.draft,
    this.items = const [],
    this.currency = '',
    this.orderDate,
    this.expectedDate,
    this.receivedDate,
    this.invoiceNumber = '',
    this.notes = '',
    this.approvedAt,
    this.invoiceKey,
    this.invoiceSha256,
    this.invoiceMime,
    this.invoiceDate,
    this.invoiceTotal,
    this.invoiceReading,
    this.receivedNotes = '',
    required this.createdAt,
  });

  @override
  final String id;
  final String? number;
  final String title;
  final String vendor;
  final String? vendorId; // registered vendor
  final String branch;
  final PurchaseStatus status;
  final List<PurchaseItem> items;
  final String currency;
  final DateTime? orderDate;
  final DateTime? expectedDate;
  final DateTime? receivedDate;
  final String invoiceNumber;
  final String notes;
  final DateTime? approvedAt;
  final String? invoiceKey; // vendor invoice scan
  final String? invoiceSha256;
  final String? invoiceMime;
  final DateTime? invoiceDate;
  final double? invoiceTotal;

  /// What was read from the invoice (AI on the server, or typed by hand).
  final Map<String, dynamic>? invoiceReading;
  final String receivedNotes;
  final DateTime createdAt;

  String get code => number ?? 'PO-${id.substring(0, 6).toUpperCase()}';
  double get total => items.fold(0, (a, i) => a + i.total);
  int get units => items.fold(0, (a, i) => a + i.quantity);
  bool get isLate =>
      status == PurchaseStatus.ordered && expectedDate != null && expectedDate!.isBefore(DateTime.now().subtract(const Duration(days: 1)));
  Set<String> get requestIds => {
    for (final i in items)
      if (i.requestId != null) i.requestId!,
  };

  Purchase copyWith({
    String? number,
    PurchaseStatus? status,
    List<PurchaseItem>? items,
    DateTime? orderDate,
    DateTime? expectedDate,
    DateTime? receivedDate,
    String? invoiceNumber,
    DateTime? approvedAt,
    String? invoiceKey,
    String? invoiceSha256,
    String? invoiceMime,
    DateTime? invoiceDate,
    double? invoiceTotal,
    Map<String, dynamic>? invoiceReading,
    String? receivedNotes,
  }) => Purchase(
    id: id,
    number: number ?? this.number,
    title: title,
    vendor: vendor,
    vendorId: vendorId,
    branch: branch,
    status: status ?? this.status,
    items: items ?? this.items,
    currency: currency,
    orderDate: orderDate ?? this.orderDate,
    expectedDate: expectedDate ?? this.expectedDate,
    receivedDate: receivedDate ?? this.receivedDate,
    invoiceNumber: invoiceNumber ?? this.invoiceNumber,
    notes: notes,
    approvedAt: approvedAt ?? this.approvedAt,
    invoiceKey: invoiceKey ?? this.invoiceKey,
    invoiceSha256: invoiceSha256 ?? this.invoiceSha256,
    invoiceMime: invoiceMime ?? this.invoiceMime,
    invoiceDate: invoiceDate ?? this.invoiceDate,
    invoiceTotal: invoiceTotal ?? this.invoiceTotal,
    invoiceReading: invoiceReading ?? this.invoiceReading,
    receivedNotes: receivedNotes ?? this.receivedNotes,
    createdAt: createdAt,
  );

  static DateTime? _d(Map<String, dynamic> j, String k) => j[k] == null ? null : DateTime.tryParse('${j[k]}');
  static String? _ds(DateTime? d) =>
      d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  factory Purchase.fromJson(Map<String, dynamic> j) => Purchase(
    id: s(j, 'id'),
    number: sn(j, 'po_number'),
    title: s(j, 'title'),
    vendor: s(j, 'vendor_name'),
    vendorId: sn(j, 'vendor_id'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    status: PurchaseStatus.parse(sn(j, 'status')),
    items: [
      for (final x in (j['items'] as List?) ?? const [])
        if (x is Map) PurchaseItem.fromJson(Map<String, dynamic>.from(x)),
    ],
    currency: s(j, 'currency'),
    orderDate: _d(j, 'order_date'),
    expectedDate: _d(j, 'expected_date'),
    receivedDate: _d(j, 'received_date'),
    invoiceNumber: s(j, 'invoice_number'),
    notes: s(j, 'notes'),
    approvedAt: dt(j, 'approved_at'),
    invoiceKey: sn(j, 'invoice_key'),
    invoiceSha256: sn(j, 'invoice_sha256'),
    invoiceMime: sn(j, 'invoice_mime'),
    invoiceDate: _d(j, 'invoice_date'),
    invoiceTotal: (j['invoice_total'] as num?)?.toDouble() ?? double.tryParse('${j['invoice_total'] ?? ''}'),
    invoiceReading: j['invoice_extracted_json'] is Map ? Map<String, dynamic>.from(j['invoice_extracted_json'] as Map) : null,
    receivedNotes: s(j, 'received_notes'),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    if (number != null) 'po_number': number,
    'title': title,
    'vendor_name': vendor.isEmpty ? null : vendor,
    'vendor_id': vendorId,
    'site_id': OrgData.siteIdOf(branch),
    'status': status.db,
    'items': [for (final i in items) i.toJson()],
    'currency': currency.isEmpty ? null : currency,
    'total_amount': total,
    'order_date': _ds(orderDate),
    'expected_date': _ds(expectedDate),
    'received_date': _ds(receivedDate),
    'invoice_number': invoiceNumber.isEmpty ? null : invoiceNumber,
    'notes': notes.isEmpty ? null : notes,
    'invoice_key': invoiceKey,
    'invoice_sha256': invoiceSha256,
    'invoice_mime': invoiceMime,
    'invoice_date': _ds(invoiceDate),
    'invoice_total': invoiceTotal,
    'invoice_extracted_json': invoiceReading,
    'received_notes': receivedNotes.isEmpty ? null : receivedNotes,
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}
