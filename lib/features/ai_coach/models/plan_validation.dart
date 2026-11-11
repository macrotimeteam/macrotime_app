/// Shared strict readers for the versioned meal-preview contract.
Map<String, dynamic> planObject(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) {
    throw const FormatException('Expected an object');
  }
  return Map<String, dynamic>.from(value);
}

String planText(Object? value, int maximum) {
  if (value is! String || value.trim().isEmpty || value.length > maximum) {
    throw const FormatException('Invalid text');
  }
  return value.trim();
}

double planNumber(Object? value, {double maximum = 100000}) {
  if (value is! num || !value.isFinite || value < 0 || value > maximum) {
    throw const FormatException('Invalid amount');
  }
  return value.toDouble();
}

List<dynamic> planList(Object? value, int maximum) {
  if (value is! List || value.isEmpty || value.length > maximum) {
    throw const FormatException('Invalid list size');
  }
  return value;
}

DateTime? planDate(Object? value) {
  if (value == null) return null;
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Invalid date');
  }
  final date = DateTime.tryParse(value);
  if (date == null ||
      calendarDate(date) != value ||
      date.year < 2000 ||
      date.year > 2100) {
    throw const FormatException('Invalid calendar date');
  }
  return date;
}

String calendarDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
