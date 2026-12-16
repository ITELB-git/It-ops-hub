/// Company branches. `ALL` is only used as a filter value.
class Branches {
  static const all = 'ALL';
  static const codes = ['KRT', 'PZU', 'WORKSHOP'];
  static const labels = {
    'ALL': 'جميع الفروع',
    'KRT': 'الخرطوم (KRT)',
    'PZU': 'بورتسودان (PZU)',
    'WORKSHOP': 'الورش والمواقع',
  };
  static String label(String code) => labels[code] ?? code;
}
