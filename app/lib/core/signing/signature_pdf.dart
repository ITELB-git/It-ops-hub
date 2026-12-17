import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'e_signature.dart';

/// A signature line on a printed form: the signature image when it was signed
/// on screen (live or saved), the line, the caption, and the stamp
/// (how, who, when, image fingerprint).
pw.Widget pdfSignature(SignatureMark? m, String caption, {double width = 200, double height = 60}) => pw.SizedBox(
  width: width,
  child: pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      if (m != null) pw.Image(pw.MemoryImage(m.png), height: height, width: width, fit: pw.BoxFit.contain) else pw.SizedBox(height: height),
      pw.Container(width: width, height: 1, color: PdfColors.grey600),
      pw.Text(caption),
      if (m != null)
        pw.Text(
          m.stamp,
          style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700),
          textAlign: pw.TextAlign.center,
        ),
    ],
  ),
);
