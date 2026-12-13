import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'app_failure.dart';

/// Friendly text for each `closer:<key>` raised by the database.
String backendMessage(String key) => switch (key) {
  'group_full' => 'This couple group already has two people.',
  'invalid_note' => 'Write a note of up to 80 characters.',
  'notes_couples_only' => 'Love notes are for couple groups.',
  'no_partner' => 'Your partner hasn’t joined yet.',
  'note_limit' => 'Wait a moment before sending another note.',
  'username_taken' => 'That username is taken. Try another one.',
  'invalid_username' =>
    'Usernames use 3–20 letters, numbers, dots or underscores.',
  'already_in_couple' =>
    'You’re already in a couple group. Leave it first to start a new one.',
  'not_a_member' => 'You are not a member of this group anymore.',
  'not_allowed' => 'Only the group owner can do that.',
  'not_authenticated' => 'Please sign in again.',
  'relationship_date_couples_only' =>
    'Only couple groups have a “together since” date.',
  'relationship_date_in_future' => 'The start date can’t be in the future.',
  'invalid_expiry' => 'Choose an expiry between 1 hour and 90 days.',
  'invalid_max_redemptions' => 'Choose between 1 and 100 uses.',
  'invitation_not_found' => 'That invitation no longer exists.',
  'use_leave_group' => 'Use “Leave group” to remove yourself.',
  'upload_incomplete' => 'The photo didn’t finish uploading. Please try again.',
  'upload_expired' => 'This upload expired. Please share the photo again.',
  'photo_not_found' => 'That photo is no longer available.',
  'renewal_required' => 'This group’s pass has ended. Renew it, or delete photos until fewer than 10 remain.',
  'upload_limit' =>
    'You’ve shared a lot of photos today. Please try again tomorrow.',
  'too_many_uploads' =>
    'Too many photos are still uploading. Wait a moment and try again.',
  'upload_too_large' => 'This photo is too large to upload.',
  'group_limit' => 'You can create up to 10 groups.',
  'membership_limit' =>
    'You can be in up to 30 groups. Leave one to join or create another.',
  'premium_required' => 'Pinning photos is part of Keeploom Memories.',
  'taken_in_future' => 'The photo date can’t be in the future.',
  'report_own_photo' =>
    'You can’t report your own photo. You can delete it instead.',
  'report_limit' =>
    'You’ve sent a lot of reports today. Please try again tomorrow.',
  'invalid_report' => 'Choose a reason for the report.',
  'report_self' => 'You can’t report yourself.',
  'invalid_block' => 'That person can’t be blocked.',
  'invalid_cover_photo' => 'Choose a photo from this group.',
  'invalid_milestone' => 'This moment can’t be moved to another group.',
  'invalid_avatar' => 'That profile photo couldn’t be saved. Please try again.',
  'invalid_upload' =>
    'Something went wrong preparing this upload. Please try again.',
  _ => 'Something went wrong. Please try again.',
};

/// Converts any repository error into an [AppFailure]. Never exposes raw
/// server messages, SQL or tokens to the UI.
AppFailure mapBackendError(Object error) {
  if (error is AppFailure) return error;
  if (error is sb.PostgrestException) {
    final match = RegExp(r'closer:([a-z_]+)').firstMatch(error.message);
    if (match != null) {
      final key = match.group(1)!;
      return BackendFailure(backendMessage(key), key: key);
    }
    if (error.code == '42501' || error.code == 'PGRST301') {
      return const PermissionFailure();
    }
    if (error.code == 'PGRST116') {
      return const PermissionFailure(
        'This group isn’t available. You may no longer be a member.',
      );
    }
    return const UnexpectedFailure();
  }
  if (error is sb.StorageException) {
    final status = int.tryParse(error.statusCode ?? '');
    if (status == 403 || status == 401) return const PermissionFailure();
    if (status == 413) {
      return const UnexpectedFailure('This photo is too large to upload.');
    }
    return const UnexpectedFailure(
      'The photo couldn’t be uploaded. Please try again.',
    );
  }
  if (error is SocketException ||
      error is TimeoutException ||
      error is sb.AuthRetryableFetchException) {
    return const NetworkFailure();
  }
  if (error is sb.AuthException) {
    return const AuthFailure('Your session has ended. Please sign in again.');
  }
  return const UnexpectedFailure();
}

/// Runs [body] and rethrows any error as an [AppFailure].
Future<T> guardBackend<T>(Future<T> Function() body) async {
  try {
    return await body();
  } catch (e) {
    throw mapBackendError(e);
  }
}
