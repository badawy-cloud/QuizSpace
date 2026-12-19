/// One line of a Cosmo conversation as the server keeps it.
///
/// The site stores the same two roles in cosmo_messages: the member's own turn
/// and Cosmo's answer. Nothing here knows about widgets or attachments; the
/// screen turns these into what it draws.
class CosmoStoredMessage {
  const CosmoStoredMessage({required this.fromUser, required this.text});

  final bool fromUser;
  final String text;
}

/// The conversation the member left behind, ready to be drawn again.
class CosmoHistory {
  const CosmoHistory({required this.conversationId, required this.messages});

  const CosmoHistory.empty() : conversationId = '', messages = const [];

  /// The server's id for this conversation, empty when there is none yet. It is
  /// handed back on the next turn so the messages keep landing in the same one.
  final String conversationId;

  final List<CosmoStoredMessage> messages;
}
