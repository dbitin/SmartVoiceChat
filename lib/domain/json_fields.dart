Map<String, Object?> objectValue(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected a JSON object.');
  }
  return value;
}

String stringValue(Object? value) {
  if (value is! String) {
    throw const FormatException('Expected a string.');
  }
  return value;
}

int integerValue(Object? value) {
  if (value is! int || value < 0) {
    throw const FormatException('Expected a nonnegative integer.');
  }
  return value;
}

double numberValue(Object? value) {
  if (value is! num || !value.isFinite || value < 0) {
    throw const FormatException('Expected a finite nonnegative number.');
  }
  return value.toDouble();
}

List<Object?> listValue(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('Expected a JSON array.');
  }
  return value;
}
