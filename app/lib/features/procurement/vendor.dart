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
    this.terms = '',
    this.notes = '',
  });

  @override
  final String id;
  final String name;
  final String type; // lookup vendor_type
  final String contactName;
  final String phone;
  final String email;
  final String terms; // sla_terms: delivery, warranty, payment
  final String notes;

  String get typeLabel => OrgData.label('vendor_type', type);
  String get contact => [contactName, phone, email].where((x) => x.isNotEmpty).join(' • ');

  factory Vendor.fromJson(Map<String, dynamic> j) => Vendor(
    id: s(j, 'id'),
    name: s(j, 'name'),
    type: s(j, 'vendor_type', 'other'),
    contactName: s(j, 'contact_name'),
    phone: s(j, 'phone'),
    email: s(j, 'email'),
    terms: s(j, 'sla_terms'),
    notes: s(j, 'contract_notes'),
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
    'sla_terms': _b(terms),
    'contract_notes': _b(notes),
  };
}
