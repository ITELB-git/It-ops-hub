import 'package:flutter/material.dart';

import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

/// The services an employee can see in the staff app.
enum StaffService {
  tickets('tickets', 'الإبلاغ عن مشكلة', 'بلاغ عطل أو مشكلة تقنية', Icons.support_agent_rounded),
  requests('requests', 'طلب جديد', 'جهاز، ملحق، بريد، حساب نظام...', Icons.add_shopping_cart_rounded),
  myItems('my_items', 'طلباتي وبلاغاتي', 'متابعة الحالة والتقييم', Icons.receipt_long_rounded),
  myDevices('my_devices', 'أجهزتي', 'الأجهزة المسلمة لك', Icons.devices_other_rounded),
  contact('contact', 'تواصل مع الدعم', 'هاتف، واتساب، بريد', Icons.phone_in_talk_rounded);

  const StaffService(this.db, this.label, this.hint, this.icon);
  final String db;
  final String label;
  final String hint;
  final IconData icon;
  static StaffService? parse(String v) => values.where((x) => x.db == v).firstOrNull;
}

/// Request types offered to employees (same codes as `it_requests.request_type`).
const staffRequestTypes = <String, (String, IconData)>{
  'new_device': ('جهاز جديد', Icons.add_box_outlined),
  'replacement': ('استبدال جهاز', Icons.published_with_changes),
  'upgrade': ('ترقية جهاز', Icons.memory),
  'accessory': ('ملحق (شاحن، ماوس، شاشة...)', Icons.cable),
  'phone': ('هاتف أو شريحة', Icons.smartphone),
  'email_account': ('بريد إلكتروني', Icons.alternate_email),
  'system_account': ('حساب في نظام (Odoo / SAP...)', Icons.manage_accounts_outlined),
  'software': ('برنامج أو ترخيص', Icons.apps),
  'other': ('أخرى', Icons.more_horiz),
};

/// Colours offered in the designer (any #RRGGBB is accepted).
const staffPalette = [
  '#0F2942',
  '#1E3A8A',
  '#0284C7',
  '#0F766E',
  '#15803D',
  '#65A30D',
  '#7C3AED',
  '#BE185D',
  '#B91C1C',
  '#C2410C',
  '#B45309',
  '#334155',
  '#38BDF8',
  '#22D3EE',
  '#FBBF24',
  '#F472B6',
  '#A3E635',
  '#FFFFFF',
];

Color staffColor(String hex) => Color(int.parse('FF${hex.replaceAll('#', '')}', radix: 16));

/// The staff app's design (server `staff_app_profiles`, one row).
class StaffAppProfile implements Entity {
  StaffAppProfile({
    required this.id,
    this.appName = 'خدمات تقنية المعلومات',
    this.companyName = '',
    this.tagline = '',
    this.logoKey,
    this.primary = '#0F2942',
    this.accent = '#38BDF8',
    this.dark = false,
    this.grid = true,
    this.rounded = true,
    this.publicUrl = '',
    this.welcome = '',
    this.supportPhone = '',
    this.supportWhatsapp = '',
    this.supportEmail = '',
    this.services = const ['tickets', 'requests', 'my_items', 'my_devices'],
    this.ticketCategories = const [],
    this.requestTypes = const ['new_device', 'accessory', 'phone', 'email_account', 'system_account', 'software', 'other'],
    this.allowPhoto = true,
    this.allowRating = true,
    this.published = false,
    this.publishedAt,
    this.version = 0,
  });

  @override
  final String id;
  final String appName;
  final String companyName;
  final String tagline;
  final String? logoKey;
  final String primary;
  final String accent;
  final bool dark;
  final bool grid;
  final bool rounded;
  final String publicUrl;
  final String welcome;
  final String supportPhone;
  final String supportWhatsapp;
  final String supportEmail;
  final List<String> services;
  final List<String> ticketCategories;
  final List<String> requestTypes;
  final bool allowPhoto;
  final bool allowRating;
  final bool published;
  final DateTime? publishedAt;
  final int version;

  bool offers(StaffService s) => services.contains(s.db);

  static List<String> _list(Object? v) => [for (final x in (v as List?) ?? const []) x.toString()];

  factory StaffAppProfile.fromJson(Map<String, dynamic> j) => StaffAppProfile(
    id: s(j, 'id'),
    appName: s(j, 'app_name', 'خدمات تقنية المعلومات'),
    companyName: s(j, 'company_name'),
    tagline: s(j, 'tagline'),
    logoKey: sn(j, 'logo_key'),
    primary: s(j, 'primary_color', '#0F2942'),
    accent: s(j, 'accent_color', '#38BDF8'),
    dark: sn(j, 'theme') == 'dark',
    grid: sn(j, 'layout') != 'list',
    rounded: sn(j, 'corner_style') != 'square',
    publicUrl: s(j, 'public_url'),
    welcome: s(j, 'welcome_text'),
    supportPhone: s(j, 'support_phone'),
    supportWhatsapp: s(j, 'support_whatsapp'),
    supportEmail: s(j, 'support_email'),
    services: j['services'] == null ? const ['tickets', 'requests', 'my_items', 'my_devices'] : _list(j['services']),
    ticketCategories: _list(j['ticket_categories']),
    requestTypes: j['request_types'] == null ? StaffAppProfile(id: '').requestTypes : _list(j['request_types']),
    allowPhoto: j['allow_photo'] != false,
    allowRating: j['allow_rating'] != false,
    published: b(j, 'is_published'),
    publishedAt: dt(j, 'published_at'),
    version: (j['published_version'] as num?)?.toInt() ?? 0,
  );

  static String? _t(String v) => v.trim().isEmpty ? null : v.trim();

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'app_name': appName.trim(),
    'company_name': _t(companyName),
    'tagline': _t(tagline),
    'logo_key': logoKey,
    'primary_color': primary,
    'accent_color': accent,
    'theme': dark ? 'dark' : 'light',
    'layout': grid ? 'grid' : 'list',
    'corner_style': rounded ? 'rounded' : 'square',
    'public_url': _t(publicUrl),
    'welcome_text': _t(welcome),
    'support_phone': _t(supportPhone),
    'support_whatsapp': _t(supportWhatsapp),
    'support_email': _t(supportEmail),
    'services': services,
    'ticket_categories': ticketCategories,
    'request_types': requestTypes,
    'allow_photo': allowPhoto,
    'allow_rating': allowRating,
    'is_published': published,
    'published_at': publishedAt?.toUtc().toIso8601String(),
    'published_version': version,
  };

  StaffAppProfile copyWith({
    String? appName,
    String? companyName,
    String? tagline,
    String? logoKey,
    String? primary,
    String? accent,
    bool? dark,
    bool? grid,
    bool? rounded,
    String? publicUrl,
    String? welcome,
    String? supportPhone,
    String? supportWhatsapp,
    String? supportEmail,
    List<String>? services,
    List<String>? ticketCategories,
    List<String>? requestTypes,
    bool? allowPhoto,
    bool? allowRating,
    bool? published,
    DateTime? publishedAt,
    int? version,
  }) => StaffAppProfile(
    id: id,
    appName: appName ?? this.appName,
    companyName: companyName ?? this.companyName,
    tagline: tagline ?? this.tagline,
    logoKey: logoKey ?? this.logoKey,
    primary: primary ?? this.primary,
    accent: accent ?? this.accent,
    dark: dark ?? this.dark,
    grid: grid ?? this.grid,
    rounded: rounded ?? this.rounded,
    publicUrl: publicUrl ?? this.publicUrl,
    welcome: welcome ?? this.welcome,
    supportPhone: supportPhone ?? this.supportPhone,
    supportWhatsapp: supportWhatsapp ?? this.supportWhatsapp,
    supportEmail: supportEmail ?? this.supportEmail,
    services: services ?? this.services,
    ticketCategories: ticketCategories ?? this.ticketCategories,
    requestTypes: requestTypes ?? this.requestTypes,
    allowPhoto: allowPhoto ?? this.allowPhoto,
    allowRating: allowRating ?? this.allowRating,
    published: published ?? this.published,
    publishedAt: publishedAt ?? this.publishedAt,
    version: version ?? this.version,
  );

  /// The same shape the server's `staff_app_config()` returns to the staff app.
  Map<String, dynamic> publicConfig({
    required String orgName,
    required List<(String, String)> categories,
    List<(String, String)> systems = const [],
  }) => {
    'id': id,
    'version': version,
    'app_name': appName,
    'company_name': companyName.trim().isEmpty ? orgName : companyName.trim(),
    'tagline': tagline,
    'logo_key': logoKey,
    'primary_color': primary,
    'accent_color': accent,
    'theme': dark ? 'dark' : 'light',
    'layout': grid ? 'grid' : 'list',
    'corner_style': rounded ? 'rounded' : 'square',
    'welcome_text': welcome,
    'support_phone': supportPhone,
    'support_whatsapp': supportWhatsapp,
    'support_email': supportEmail,
    'services': services,
    'request_types': requestTypes,
    'allow_photo': allowPhoto,
    'allow_rating': allowRating,
    'ticket_categories': [
      for (final c in categories)
        if (ticketCategories.isEmpty || ticketCategories.contains(c.$1)) {'code': c.$1, 'label': c.$2},
    ],
    'systems': [
      for (final c in systems) {'code': c.$1, 'label': c.$2},
    ],
  };
}
