# التشغيل والنشر

## 1) تجربة سريعة على جهاز واحد (بدون خادم)
ثبّت التطبيق وافتحه: يبدأ فارغاً تماماً من أي بيانات، ويطلب إنشاء حساب مدير تقنية المعلومات (الاسم + PIN).
بعدها من **الإعدادات ← إعدادات الجهة** اضبط:
- اسم الجهة (اختياري، يظهر فقط في النماذج المطبوعة)
- الفروع، وتصنيفات البلاغات، ومشغلي الشرائح

ثم أدخل أجهزة وموظفي جهتك. ومن **الإعدادات ← البيانات** يمكن مسح كل البيانات والبدء من جديد. كلمات مرور الأجهزة تُدخل من شاشة
تعديل كل جهاز فتُحفظ مشفرة.

## 2) تجهيز الخادم المركزي (ليتزامن الويندوز والهواتف)
اختر أحد الخيارين:
- **Supabase Cloud** (الأسهل): أنشئ مشروعاً على supabase.com.
- **استضافة ذاتية على سيرفر الشركة**: Supabase Self-Hosting عبر Docker (يعمل على Windows Server مع Docker/WSL2 أو على Linux).

ثم:
1. نفّذ ملفَّي `backend/supabase/migrations/` بالترتيب (`supabase db push`، أو الصقهما في SQL Editor).
2. أنشئ مفتاح الخزنة ونشّر وظائف الخادم (التفاصيل في `docs/API.md`):
   ```bash
   supabase secrets set VAULT_KEY_ID=k1 VAULT_KEY_k1=$(openssl rand -base64 32)
   supabase functions deploy vault
   supabase functions deploy invite-user
   # Optional: automatic reading of signed custody forms with Claude.
   # Without this key the app still works; technicians type the reading by hand.
   supabase secrets set ANTHROPIC_API_KEY=<key from console.anthropic.com>
   supabase functions deploy extract-custody
   ```
   احتفظ بنسخة من المفتاح في مكان آمن؛ بدونه لا يمكن قراءة كلمات المرور المخزنة.
3. حدّد نطاق بريد الجهة وأنشئ أول مدير (مرة واحدة فقط، من SQL Editor):
   ```sql
   update org_settings set allowed_email_domains = '{company.com}';
   insert into it_users (role_id, email, username, full_name)
   select id, 'manager@company.com', 'manager', 'مدير تقنية المعلومات' from roles where code = 'it_manager';
   ```
   ثم من Authentication → Users ← Invite user أرسل دعوة لنفس البريد، وبعد قبولها نفّذ:
   ```sql
   select link_account_by_email((select id from auth.users where email = 'manager@company.com'), 'manager@company.com');
   ```
   بعد ذلك يضيف المدير بقية الموظفين من شاشة «فريق IT والصلاحيات» (دعوة ببريد الجهة)، ويحدد دور وفروع وصلاحيات كل واحد.
   ويمكن أيضاً ضبط نطاقات البريد من الإعدادات ← إعدادات الجهة.
4. أول دخول للموظف المدعو يكون من زر «أول دخول / نسيت كلمة المرور» في شاشة الدخول: يصله رمز على بريده ثم يختار كلمة مروره.
   لذلك عدّل قالب البريد في Supabase (Authentication ← Email Templates ← Magic Link) ليحتوي على الرمز `{{ .Token }}`، مثلاً:
   `رمز الدخول إلى ITMS: {{ .Token }}`. ويُفضّل إيقاف التسجيل الذاتي (Authentication ← Sign In / Providers ← Allow new users to sign up = Off).
5. في التطبيق: الإعدادات ← الخادم المركزي ← ضع `Project URL` و`anon/publishable key` ثم أعد تشغيل التطبيق.
   لنقل البيانات الحالية من جهاز إلى الخادم: الإعدادات ← «رفع كل البيانات المحلية إلى الخادم».

بديلاً عن الخطوة 5 يمكن بناء نسخ متصلة مسبقاً:
```bash
flutter build windows --dart-define=SUPABASE_URL=https://xxxx.supabase.co --dart-define=SUPABASE_ANON_KEY=xxxx
```

## 3) بناء نسخ التثبيت
البناء في `.github/workflows/build.yml` **يدوي**: من GitHub ← Actions ← Build ITMS ← Run workflow (أو بوسم إصدار `v1.0.0`). ينتج:
- **Windows**: ملف تثبيت `ITMS-Setup-1.0.0.exe` (Inno Setup، بالعربية) + نسخة محمولة.
- **Android**: `app-release.apk` للتثبيت المباشر و`app-release.aab` لمتجر Google Play.
- **iOS** (متوقف حالياً، لإعادته احذف سطر `if: false` من مهمة ios): `ITMS-unsigned.ipa` — يحتاج توقيعاً بحساب Apple Developer (99$ سنوياً) ثم التوزيع عبر
  TestFlight أو Apple Business Manager. التثبيت على الآيفون غير ممكن بدون هذا الحساب (قيد من Apple).

يمكن وضع `SUPABASE_URL` و`SUPABASE_ANON_KEY` في GitHub → Settings → Secrets لتخرج النسخ متصلة بالخادم.

البناء يدوياً (يحتاج Flutter 3.50+):
```bash
cd app
flutter pub get
flutter build windows --release        # على ويندوز (Visual Studio 2022 + C++ desktop)
flutter build apk --release            # Android SDK
flutter build ipa                       # على ماك مع Xcode وحساب Apple
```

### توقيع Android للإصدار الرسمي
النسخة الحالية موقعة بمفتاح التطوير (تكفي للتثبيت المباشر داخل الشركة). للنشر على Google Play أنشئ keystore
وأضفه في `android/app/build.gradle.kts` حسب توثيق Flutter: https://docs.flutter.dev/deployment/android

## 4) الاختبارات
```bash
cd app
flutter analyze
flutter test --exclude-tags screenshots       # 10 اختبارات: الصلاحيات، الخزنة، الدخول، المستودع، التراخيص، عدم وجود بيانات مضمّنة، وفتح كل الشاشات بمقاسي ويندوز وهاتف
flutter test test/screenshots --update-goldens  # يولّد لقطات الشاشات في test/screenshots/out
```
