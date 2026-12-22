// Only these fixed labels may be copied from a private test log to Actions.
enum JourneyStep {
  startSender,
  startReceiver,
  lookup,
  sendRequest,
  acceptRequest,
  verifyContacts,
  outboundMessageAndReceipt,
  replyAndReceipt,
  dial,
  ringCard,
  decline,
  releaseNames,
  torBootstrap,
  torExitCheck,
  torRelaySignIn,
  torOnionSignIn,
  torPacket,
  torRelayCheck,
  torLookup,
  filesOpen,
  filesUpload,
  filesNotification,
  filesSearch,
  filesDownload,
  filesDelete,
  filesRemoval,
  filesCleanup;

  String get marker => 'UPLINK_JOURNEY_STEP/$name';
  static final byMarker = {for (final step in values) step.marker: step};
}
