# معمارية ITMS

منتج عام لأي قسم تقنية معلومات في أي جهة: لا يحتوي على اسم جهة أو بيانات ثابتة، وكل ما يخص الجهة يُضبط من الإعدادات.

تطبيق واحد بكود واحد (Flutter) يعمل على **Windows** و**Android** و**iPhone/iPad** (وأيضاً macOS والويب)،
ويتصل بخادم مركزي واحد حتى يرى الجميع نفس البيانات لحظياً، مع استمرار العمل بدون إنترنت.

```
┌──────────────────────────── أجهزة المستخدمين ────────────────────────────┐
│  Windows (EXE/Installer)     Android (APK/AAB)      iPhone / iPad (IPA)   │
│  ┌─────────────────────────────────────────────────────────────────────┐ │
│  │ Presentation  : شاشات Flutter متجاوبة (سايدبار للويندوز، تبويبات للهاتف) │ │
│  │ Application   : Use cases لكل وحدة — تتحقق من الصلاحية وتكتب سجل التدقيق │ │
│  │ Domain        : Device / Employee / Sim / Ticket / License / Audit      │ │
│  │ Data          : Repository → LocalStore (SQLite)  ⇄  SyncService        │ │
│  │ Security      : RBAC + خزنة AES-256-GCM (مفتاحها في Keychain/Keystore/DPAPI) │ │
│  └─────────────────────────────────────────────────────────────────────┘ │
└───────────────────────────────────┬──────────────────────────────────────┘
                                    │ HTTPS (REST + Auth JWT)
┌───────────────────────────────────▼──────────────────────────────────────┐
│ الخادم المركزي: Supabase (PostgreSQL) — سحابي أو مستضاف على سيرفر الشركة (Docker) │
│  • Auth: دعوة ببريد الجهة فقط، الدور والصلاحيات من it_users و my_profile()       │
│  • Row Level Security: الصلاحيات ونطاق الفرع تُفرض داخل قاعدة البيانات            │
│  • vault_secrets + Edge Function vault: تشفير AES-256-GCM، الكشف بصلاحية ويُسجَّل  │
│  • audit_logs: Triggers تسجل كل إضافة/تعديل/حذف + كل كشف لكلمة مرور              │
│  • sync_pull / sync_push: مزامنة بمؤشر آمن وكشف التعارض (docs/API.md)            │
│  • Storage: نماذج العهدة الموقعة والمرفقات وملفات الاستيراد                      │
└──────────────────────────────────────────────────────────────────────────┘
```

## الطبقات داخل التطبيق (`app/lib`)

| المجلد | المسؤولية |
|---|---|
| `core/config` | الإعدادات: رابط الخادم، وإعدادات الجهة (الاسم الاختياري، الفروع، تصنيفات البلاغات، مشغلو الشرائح) |
| `core/storage` | `LocalStore` (SQLite على الأجهزة، localStorage على الويب) + `Repository<T>` عام (التطبيق يُشحن بدون أي بيانات) |
| `core/sync` | `SyncService` (رفع الأعمدة المعدلة فقط، دمج على مستوى الحقل عند التعارض، سحب بمؤشر آمن؛ التفاصيل في `docs/API.md`) + `AuditService` |
| `core/security` | `AppRole`/`Permission` (مصفوفة الصلاحيات)، تسجيل الدخول المحلي والسحابي، خزنة كلمات المرور |
| `core/layout` | الهيكل المتجاوب: شريط جانبي على الشاشات العريضة، قائمة + شريط سفلي على الهاتف |
| `core/di.dart` | ربط كل شيء عبر Riverpod (Providers) |
| `features/<وحدة>` | `domain.dart` (النماذج) + `application.dart` (العمليات) + `*_page.dart` (الواجهة) |

الوحدات: لوحة القيادة، الأجهزة والشبكات، الموظفون والعهد (ملف 360° + نموذج A4 بالتوقيع وطباعة PDF)،
الشرائح، بلاغات الدعم الفني، التراخيص، سجل التدقيق، فريق IT والصلاحيات، الإعدادات.

## وضعا التشغيل

1. **وضع مستقل** (افتراضي إن لم يُضبط خادم): كل البيانات مشفرة على الجهاز، والدخول بمستخدمين محليين ورمز PIN
   (PBKDF2). مناسب للتجربة أو لجهاز واحد.
2. **وضع الخادم**: يُضبط رابط Supabase عند البناء (`--dart-define`) أو من شاشة الإعدادات.
   الدخول بحسابات Supabase، والمزامنة تلقائية كل دقيقتين وعند الطلب. عند انقطاع الإنترنت يستمر العمل
   محلياً وتُرفع التعديلات عند عودة الاتصال.

## مصفوفة الصلاحيات

هذه هي **الصلاحيات الافتراضية لكل دور**. من شاشة «فريق IT والصلاحيات» يمنح المدير أو يسحب أي صلاحية من
أصل 54 لكل موظف على حدة، ويحدد فروعه ويوقف حسابه. القواعد (تُطبق في البرنامج وعلى الخادم معاً):
لا أحد يعدّل دوره أو صلاحياته بنفسه، ولا يمنح دوراً أعلى من دوره أو صلاحية لا يملكها، ولا يعدّل من هو أعلى منه،
ويبقى مدير مفعّل واحد على الأقل. القائمة الكاملة في `app/lib/core/security/permission_catalog.dart`.

| العملية | IT Manager | IT Specialist | Help Desk |
|---|:-:|:-:|:-:|
| عرض البيانات | ✓ | ✓ (فرعه إن حُدد) | ✓ (فرعه إن حُدد) |
| إضافة/تعديل أجهزة وشرائح وموظفين | ✓ | ✓ | ✗ |
| حفظ كلمة مرور في الخزنة | ✓ | ✓ | ✗ |
| **كشف** كلمة مرور | ✓ (يُسجَّل) | ✗ (المحاولة تُسجَّل) | ✗ (المحاولة تُسجَّل) |
| تغيير حالة شريحة | ✓ | ✓ | ✗ |
| فتح ومعالجة البلاغات | ✓ | ✓ | ✓ |
| التراخيص (إضافة/تجديد) | ✓ | ✓ | ✗ |
| الحذف | ✓ | ✗ | ✗ |
| سجل التدقيق الكامل وإدارة المستخدمين | ✓ | سجله فقط | سجله فقط |

نفس المصفوفة مطبقة مرتين: في التطبيق (`core/security/rbac.dart`) وفي قاعدة البيانات (سياسات RLS)،
فلا يمكن تجاوزها حتى لو عُدِّل التطبيق.

## الأمان

- كلمات مرور الأجهزة لا تُخزَّن أبداً في جداول البيانات العادية ولا في ملف البيانات الأولية.
- محلياً: AES-256-GCM بمفتاح في مخزن النظام الآمن (Windows DPAPI / Android Keystore / iOS Keychain).
- على الخادم: AES-256-GCM داخل Edge Function `vault` بمفتاح في أسرار الخادم؛ الجدول لا يُقرأ من التطبيق، والكشف فقط لمن يملك صلاحية `vault.reveal` عبر `vault_authorize_reveal()`.
- كل كشف لكلمة مرور وكل محاولة مرفوضة تُسجَّل في سجل التدقيق.

## Interface language (Arabic / English)

The code is written in Arabic. English is chosen per device (login screen,
side menu, or Settings → Language) and saved under `cfg.lang`; the whole app
rebuilds left-to-right.

- `app/i18n/en.json` maps each Arabic string, as written in the code, to
  English. Interpolations are `{0}`, `{1}`… in the order they appear.
- `python3 tool/gen_i18n.py` (run in `app/`) builds
  `lib/core/i18n/en_strings.dart` and, with `--missing`, lists Arabic strings
  that have no English yet. Run it after adding text.
- Translation happens where text is shown: `lib/core/i18n/text.dart` replaces
  Flutter's `Text` (files import material `hide Text`), and `tr()` wraps the
  plain strings Flutter draws itself (`labelText`, `hintText`, `tooltip`…).
  Stored values, comparisons and data entered by users stay as they are.
- Printed company forms (financial approval, payment-request e-mail) stay in
  Arabic on purpose. The employees app (staff) is still Arabic only.

## Smart import (Reports → الاستيراد الذكي)

`lib/features/reports/smart_import.dart` reads any Excel, CSV/TSV or JSON
file (Odoo/SAP exports included), finds the header row under report titles,
recognises the kind of data in each sheet (devices, employees, SIMs,
licenses) and which column holds which field (Arabic and English names,
ERP field names), and keeps only rows that fit: furniture, vehicles, total
lines, rows without a phone number or expiry date are left out with a
reason. Unknown branches go to a chosen default branch; unknown holders are
left empty. The rows then go through the normal import checks
(`DataIo.smartPreview` → `commit`), employees first so devices in the same
file find their holder. The person can change the type and each column
before importing; the choice is remembered per set of columns
(`import.smart.maps` in local meta). Add new column names to `smartFields`.
