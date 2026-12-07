class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;

  /// HTTP status when the error came from a response, so callers can tell a
  /// missing endpoint from a network failure.
  final int? statusCode;

  @override
  String toString() => message;
}
