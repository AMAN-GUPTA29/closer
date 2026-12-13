import 'package:flutter/foundation.dart';

/// A short note one partner leaves for the other in a couple group. Only the
/// latest note per person is kept.
@immutable
class LoveNote {
  const LoveNote({
    required this.groupId,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.senderName,
  });

  factory LoveNote.fromJson(Map<String, dynamic> json) {
    final sender = json['sender'] as Map<String, dynamic>?;
    return LoveNote(
      groupId: json['group_id'] as String,
      senderId: json['sender_id'] as String,
      body: json['body'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      senderName: sender?['display_name'] as String?,
    );
  }

  /// The longest note, in characters (the server checks it too).
  static const maxLength = 80;

  final String groupId;
  final String senderId;
  final String body;
  final DateTime createdAt;
  final String? senderName;

  /// "Emma" from "Emma Rao"; "Your partner" when the name is unknown.
  String get senderFirstName {
    final first = (senderName ?? '').trim().split(' ').first;
    return first.isEmpty ? 'Your partner' : first;
  }
}
