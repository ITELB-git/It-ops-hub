# التشغيل والنشر

## 1) تجربة سريعة على جهاز واحد (بدون خادم)
ثبّت التطبيق وافتحه: يطلب إنشاء حساب مدير تقنية المعلومات (الاسم + PIN)، مع خيار تحميل بيانات تجريبية بأسماء وهمية.
بعدها من **الإعدادات ← إعدادات الجهة** اضبط:
- اسم الجهة (اختياري، يظهر فقط في النماذج المطبوعة)
- الفروع، وتصنيفات البلاغات، ومشغلي الشرائح

ومن **الإعدادات ← البيانات** يمكن مسح البيانات التجريبية والبدء ببيانات جهتك. كلمات مرور الأجهزة تُدخل من شاشة
تعديل كل جهاز فتُحفظ مشفرة.

## 2) تجهيز الخادم المركزي (ليتزامن الويندوز والهواتف)
اختر أحد الخيارين:
- **Supabase Cloud** (الأسهل): أنشئ مشروعاً على supabase.com.
- **استضافة ذاتية على سيرفر الشركة**: Supabase Self-Hosting عبر Docker (يعمل على Windows Server مع Docker/WSL2 أو على Linux).

ثم:
1. نفّذ ملف `backend/supabase/migrations/20261216000001_init.sql` في SQL Editor (أو `supabase db push`).
2. أنشئ مفتاح الخزنة (مرة واحدة، واحتفظ به في مكان آمن):
   ```sql
   select vault.create_secret('<مفتاح عشوائي طويل 32 حرفاً أو أكثر>', 'itops_vault_key');
   ```
3. أنشئ المستخدمين من Authentication → Users، ثم امنح كل مستخدم دوره:
   ```sql
   insert into profiles (user_id, full_name, role, branch)
   values ('<uuid المستخدم>', 'اسم المستخدم', 'it_manager', null);      -- null = كل الفروع
   -- الأدوار: it_manager | it_specialist | help_desk   والفرع: رمز من جدول branches
   ```
4. في التطبيق: الإعدادات ← الخادم المركزي ← ضع `Project URL` و`anon/publishable key` ثم أعد تشغيل التطبيق.
   لنقل البيانات الحالية من جهاز إلى الخادم: الإعدادات ← «رفع كل البيانات المحلية إلى الخادم».

بديلاً عن الخطوة 4 يمكن بناء نسخ متصلة مسبقاً:
```bash
flutter build windows --dart-define=SUPABASE_URL=https://xxxx.supabase.co --dart-define=SUPABASE_ANON_KEY=xxxx
```

## 3) بناء نسخ التثبيت
البناء في `.github/workflows/build.yml` **يدوي**: من GitHub ← Actions ← Build IT-Ops Hub ← Run workflow (أو بوسم إصدار `v1.0.0`). ينتج:
- **Windows**: ملف تثبيت `IT-Ops-Hub-Setup-1.0.0.exe` (Inno Setup، بالعربية) + نسخة محمولة.
- **Android**: `app-release.apk` للتثبيت المباشر و`app-release.aab` لمتجر Google Play.
- **iOS** (متوقف حالياً، لإعادته احذف سطر `if: false` من مهمة ios): `IT-Ops-Hub-unsigned.ipa` — يحتاج توقيعاً بحساب Apple Developer (99$ سنوياً) ثم التوزيع عبر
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
flutter test --exclude-tags screenshots       # 9 اختبارات: الصلاحيات، الخزنة، الدخول، المستودع، التراخيص، البيانات التجريبية، وفتح كل الشاشات بمقاسي ويندوز وهاتف
flutter test test/screenshots --update-goldens  # يولّد لقطات الشاشات في test/screenshots/out
```
