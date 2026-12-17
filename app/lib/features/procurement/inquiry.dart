import 'package:flutter/material.dart';

import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

/// Where a WhatsApp inquiry to a vendor stands.
enum InquiryStatus {
  queued('queued', 'بانتظار الإرسال', AppColors.muted, Icons.schedule_send_outlined),
  sent('sent', 'أُرسلت — بانتظار رد المورد', AppColors.sky, Icons.mark_chat_unread_outlined),
  failed('failed', 'تعذّر الإرسال', AppColors.rose, Icons.error_outline_rounded),
  replied('replied', 'ردّ المورد', AppColors.violet, Icons.mark_chat_read_outlined),
  available('available', 'المنتج متوفر', AppColors.emerald, Icons.check_circle_outline_rounded),
  unavailable('unavailable', 'غير متوفر لدى المورد', AppColors.rose, Icons.remove_shopping_cart_outlined),
  invoiced('invoiced', 'وصلت الفاتورة', AppColors.navy2, Icons.receipt_long_rounded),
  closed('closed', 'أُرسل طلب الصرف', AppColors.emerald, Icons.task_alt_rounded);

  const InquiryStatus(this.db, this.label, this.color, this.icon);
  final String db;
  final String label;
  final Color color;
  final IconData icon;
  static InquiryStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => queued);

  /// Still waiting for something from the vendor or from us.
  bool get isOpen => this != unavailable && this != closed && this != failed;

  /// The vendor has answered (so the request is being bought).
  bool get answered => this == replied || this == available || this == invoiced || this == closed;
}

/// A message the vendor sent back (text and/or a file such as the invoice).
class InquiryReply {
  const InquiryReply({required this.at, this.text = '', this.mediaKey, this.mime, this.manual = false});
  final DateTime at;
  final String text;
  final String? mediaKey;
  final String? mime;
  final bool manual; // typed in by IT (reply came outside the app)

  factory InquiryReply.fromJson(Map<String, dynamic> j) => InquiryReply(
    at: dt(j, 'at') ?? DateTime.now(),
    text: s(j, 'text'),
    mediaKey: sn(j, 'media_key'),
    mime: sn(j, 'mime'),
    manual: b(j, 'manual'),
  );
  Map<String, dynamic> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'text': text,
    'media_key': mediaKey,
    'mime': mime,
    if (manual) 'manual': true,
  };
}

/// One WhatsApp message to a vendor about a request (server `vendor_inquiries`),
/// with the vendor's replies, the invoice they sent and the payment request
/// ("طلب صرف") prepared for accounting.
class VendorInquiry implements Entity {
  VendorInquiry({
    required this.id,
    this.requestId,
    required this.vendorId,
    this.branch = '',
    required this.message,
    this.status = InquiryStatus.queued,
    this.manual = false,
    this.sentAt,
    this.sendError,
    this.replies = const [],
    this.invoiceKey,
    this.invoiceMime,
    this.invoiceReading,
    this.amount,
    this.currency = '',
    this.paymentNumber,
    this.paymentSentAt,
    this.paymentTo,
    this.paymentCompany,
    this.paymentAccount,
    required this.createdAt,
  });

  @override
  final String id;
  final String? requestId;
  final String vendorId;
  final String branch;
  final String message;
  final InquiryStatus status;
  final bool manual; // sent from the person's own WhatsApp (no Business API)
  final DateTime? sentAt;
  final String? sendError;
  final List<InquiryReply> replies;
  final String? invoiceKey;
  final String? invoiceMime;
  final Map<String, dynamic>? invoiceReading;
  final double? amount;
  final String currency;
  final String? paymentNumber;
  final DateTime? paymentSentAt;
  final String? paymentTo;
  final String? paymentCompany; // lookup 'company' code printed on the form
  final String? paymentAccount; // beneficiary account printed on the form
  final DateTime createdAt;

  DateTime? get lastReplyAt => replies.isEmpty ? null : replies.last.at;

  VendorInquiry copyWith({
    InquiryStatus? status,
    bool? manual,
    DateTime? sentAt,
    String? sendError,
    bool clearError = false,
    List<InquiryReply>? replies,
    String? invoiceKey,
    String? invoiceMime,
    Map<String, dynamic>? invoiceReading,
    double? amount,
    String? currency,
    String? paymentNumber,
    DateTime? paymentSentAt,
    String? paymentTo,
    String? paymentCompany,
    String? paymentAccount,
  }) => VendorInquiry(
    id: id,
    requestId: requestId,
    vendorId: vendorId,
    branch: branch,
    message: message,
    status: status ?? this.status,
    manual: manual ?? this.manual,
    sentAt: sentAt ?? this.sentAt,
    sendError: clearError ? null : (sendError ?? this.sendError),
    replies: replies ?? this.replies,
    invoiceKey: invoiceKey ?? this.invoiceKey,
    invoiceMime: invoiceMime ?? this.invoiceMime,
    invoiceReading: invoiceReading ?? this.invoiceReading,
    amount: amount ?? this.amount,
    currency: currency ?? this.currency,
    paymentNumber: paymentNumber ?? this.paymentNumber,
    paymentSentAt: paymentSentAt ?? this.paymentSentAt,
    paymentTo: paymentTo ?? this.paymentTo,
    paymentCompany: paymentCompany ?? this.paymentCompany,
    paymentAccount: paymentAccount ?? this.paymentAccount,
    createdAt: createdAt,
  );

  factory VendorInquiry.fromJson(Map<String, dynamic> j) => VendorInquiry(
    id: s(j, 'id'),
    requestId: sn(j, 'request_id'),
    vendorId: s(j, 'vendor_id'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    message: s(j, 'message_text'),
    status: InquiryStatus.parse(sn(j, 'status')),
    manual: sn(j, 'channel') == 'whatsapp_manual',
    sentAt: dt(j, 'sent_at'),
    sendError: sn(j, 'send_error'),
    replies: [
      for (final x in (j['replies'] as List?) ?? const [])
        if (x is Map) InquiryReply.fromJson(Map<String, dynamic>.from(x)),
    ],
    invoiceKey: sn(j, 'invoice_key'),
    invoiceMime: sn(j, 'invoice_mime'),
    invoiceReading: j['invoice_extracted_json'] is Map ? Map<String, dynamic>.from(j['invoice_extracted_json'] as Map) : null,
    amount: (j['quoted_amount'] as num?)?.toDouble() ?? double.tryParse('${j['quoted_amount'] ?? ''}'),
    currency: s(j, 'currency'),
    paymentNumber: sn(j, 'payment_request_number'),
    paymentSentAt: dt(j, 'payment_request_sent_at'),
    paymentTo: sn(j, 'payment_request_to'),
    paymentCompany: sn(j, 'payment_company'),
    paymentAccount: sn(j, 'payment_account'),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'request_id': requestId,
    'vendor_id': vendorId,
    'site_id': OrgData.siteIdOf(branch),
    'message_text': message,
    'status': status.db,
    'channel': manual ? 'whatsapp_manual' : 'whatsapp_api',
    'sent_at': sentAt?.toUtc().toIso8601String(),
    'send_error': sendError,
    'replies': [for (final r in replies) r.toJson()],
    'last_reply_at': lastReplyAt?.toUtc().toIso8601String(),
    'invoice_key': invoiceKey,
    'invoice_mime': invoiceMime,
    'invoice_extracted_json': invoiceReading,
    'quoted_amount': amount,
    'currency': currency.isEmpty ? null : currency,
    'payment_request_number': paymentNumber,
    'payment_request_sent_at': paymentSentAt?.toUtc().toIso8601String(),
    'payment_request_to': paymentTo,
    'payment_company': paymentCompany,
    'payment_account': paymentAccount,
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}
