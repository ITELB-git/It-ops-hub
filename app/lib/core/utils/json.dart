/// Small helpers for reading loosely-typed JSON maps.
String s(Map<String, dynamic> j, String k, [String def = '']) => (j[k] ?? def).toString();
String? sn(Map<String, dynamic> j, String k) => j[k]?.toString();
bool b(Map<String, dynamic> j, String k) => j[k] == true || j[k] == 1;
DateTime? dt(Map<String, dynamic> j, String k) =>
    j[k] == null ? null : DateTime.tryParse(j[k].toString())?.toLocal();
