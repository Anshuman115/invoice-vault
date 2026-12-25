class CommittedMutationException implements Exception {
  const CommittedMutationException(this.cause);

  final Object cause;

  @override
  String toString() => 'Change saved, but follow-up processing failed: $cause';
}
