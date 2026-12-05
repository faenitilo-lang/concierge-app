import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

/// A file the person chose: its name and bytes.
class PickedFile {
  const PickedFile(this.name, this.bytes);
  final String name;
  final List<int> bytes;
}

/// How the app asks the phone for a file and a date. Tests pass their own.
class Pickers {
  const Pickers({this.file = pickDocumentFile, this.date = pickExpiryDate});
  final Future<PickedFile?> Function() file;
  final Future<DateTime?> Function(BuildContext context, DateTime today) date;
}

/// The phone's file picker: photos and PDFs only, read into memory (documents are under 10 MB).
Future<PickedFile?> pickDocumentFile() async {
  final r = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png', 'pdf'],
    withData: true,
  );
  final f = r?.files.single;
  final bytes = f?.bytes;
  if (f == null || bytes == null) return null;
  return PickedFile(f.name, bytes);
}

Future<DateTime?> pickExpiryDate(BuildContext context, DateTime today) => showDatePicker(
      context: context,
      helpText: 'Expiry date on the document',
      initialDate: today.add(const Duration(days: 365)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 3653)),
    );
