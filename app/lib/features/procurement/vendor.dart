import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

/// A registered supplier (server `vendors`).
class Vendor implements Entity {
  Vendor({
    required this.id,
    required this.name,
    this.type = 'hardware',
    this.contactName = '',
    this.phone = '',
    this.email = '',
    this.whatsapp = '',
    this.terms = '',
    this.notes = '',
    this.billService = '',
    this.bankAccount = '',
    this.paymentCompany = '',
  });

  @override
  final String id;
  final String name;
  final String type; // lookup vendor_type
  final String contactName;
  final String phone;
  final String email;
  final String whatsapp; // E.164, e.g. +249912345678
  final String terms; // sla_terms: delivery, warranty, payment
  final String notes;

  /// 'internet' or 'sims' when the vendor bills the IT department every month
  /// (its bills arriving by WhatsApp or e-mail are registered automatically).
  final String billService;

  /// Beneficiary account last typed on a payment request for this vendor.
  final String bankAccount;

  /// Group company (lookup 'company') last used on its payment requests.
  final String paymentCompany;

  Vendor copyWith({String? whatsapp, String? bankAccount, String? paymentCompany}) => Vendor(
    id: id,
    name: name,
    type: type,
    contactName: contactName,
    phone: phone,
    email: email,
    whatsapp: whatsapp ?? this.whatsapp,
    terms: terms,
    notes: notes,
    billService: billService,
    bankAccount: bankAccount ?? this.bankAccount,
    paymentCompany: paymentCompany ?? this.paymentCompany,
  );

  String get typeLabel => OrgData.label('vendor_type', type);
  String get contact => [
    contactName,
    phone,
    if (whatsapp.isNotEmpty && whatsapp != normalizePhone(phone)) 'واتساب \u2066$whatsapp\u2069',
    email,
  ].where((x) => x.isNotEmpty).join(' • ');

  factory Vendor.fromJson(Map<String, dynamic> j) => Vendor(
    id: s(j, 'id'),
    name: s(j, 'name'),
    type: s(j, 'vendor_type', 'other'),
    contactName: s(j, 'contact_name'),
    phone: s(j, 'phone'),
    email: s(j, 'email'),
    whatsapp: s(j, 'whatsapp'),
    terms: s(j, 'sla_terms'),
    notes: s(j, 'contract_notes'),
    billService: s(j, 'bill_service'),
    bankAccount: s(j, 'bank_account'),
    paymentCompany: s(j, 'payment_company'),
  );

  static String? _b(String v) => v.trim().isEmpty ? null : v.trim();

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name.trim(),
    'vendor_type': type,
    'contact_name': _b(contactName),
    'phone': _b(phone),
    'email': _b(email),
    'whatsapp': _b(whatsapp),
    'sla_terms': _b(terms),
    'contract_notes': _b(notes),
    'bill_service': _b(billService),
    'bank_account': _b(bankAccount),
    'payment_company': _b(paymentCompany),
  };
}

/// International number as WhatsApp expects it (+ and 7–15 digits), or ''
/// when [raw] can't be one. Arabic-Indic digits, spaces, dashes and a leading
/// 00 are accepted.
String normalizePhone(String raw) {
  const ar = '٠١٢٣٤٥٦٧٨٩', fa = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final ch in raw.trim().split('')) {
    final i = ar.indexOf(ch), j = fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : (j >= 0 ? '$j' : ch));
  }
  var v = b.toString().replaceAll(RegExp(r'[\s\-().]'), '');
  if (v.startsWith('00')) v = '+${v.substring(2)}';
  return RegExp(r'^\+[1-9][0-9]{6,14}$').hasMatch(v) ? v : '';
}
