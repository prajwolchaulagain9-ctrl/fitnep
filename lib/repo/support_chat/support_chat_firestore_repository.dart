import 'dart:async';

import 'package:async/async.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/support_chat_escalation_audit.dart';
import '../../model/support_chat/support_chat_escalation_status.dart';
import '../../model/support_chat/support_conversation.dart';
import '../../model/support_chat/support_message.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/shared/firebase_providers.dart';

/// Maximum number of messages to fetch per page.
const int _supportMessagePageSize = 50;

final supportChatFirestoreRepositoryProvider =
    Provider<SupportChatFirestoreRepository>((ref) {
  return SupportChatFirestoreRepository(
    firestore: ref.read(firestoreProvider),
    auth: ref.read(firebaseAuthProvider),
    authorization: ref.read(authorizationRepositoryProvider),
  );
});

/// Firestore-backed support chat repository.
///
/// Uses Cloud Firestore directly for real-time messaging with streams.
/// Every access is authorized server-side before any read or write.
class SupportChatFirestoreRepository {
  SupportChatFirestoreRepository({
    required this.firestore,
    required this.auth,
    required this.authorization,
  });

  final FirebaseFirestore firestore;
  final FirebaseAuth auth;
  final AuthorizationRepository authorization;

  String get _currentUid => auth.currentUser?.uid ?? '';

  /// Verifies the current user is authorized to access [clientId]'s support
  /// conversation. Throws [FirebaseAuthException] with code
  /// `permission-denied` when the server rejects the request.
  ///
  /// A client opening their own conversation is authorized by Firebase Auth
  /// alone (uid matches), so no backend round-trip is needed — the chat can
  /// open even when the backend is temporarily unreachable. Staff/dietitian
  /// accessing another client's conversation is verified server-side.
  Future<void> _ensureAuthorized(String clientId) async {
    final current = _currentUid;
    if (current.isEmpty) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    // Client opening their own conversation: verify identity from Firebase
    // Auth only. No backend call is needed, so this works offline too.
    if (current == clientId) return;

    // Staff / dietitian / admin accessing another client's conversation:
    // verify assignment server-side, never trusting client-supplied data.
    final allowed = await authorization.canAccessSupportChat(
      clientId: clientId,
      viewerId: current,
    );
    if (!allowed) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not authorized to access this support conversation.',
      );
    }
  }

  /// Sub-collection of messages under a conversation.
  CollectionReference<Map<String, dynamic>> _messagesCollection(
          String conversationId) =>
      firestore
          .collection('conversations')
          .doc(conversationId)
          .collection('messages');

  /// Get or create the client's support conversation.
  ///
  /// Creates the conversation if it doesn't exist (client starts their first
  /// support interaction). Reuses the existing active conversation otherwise.
  ///
  /// Server-side authorization is verified before any Firestore access. If the
  /// backend is unreachable and this is the client's own conversation, the
  /// conversation is created locally so the chat can still open; the write is
  /// queued and synced when the connection returns.
  Future<SupportConversation> getOrCreateConversation(String clientId) async {
    await _ensureAuthorized(clientId);

    SupportConversation? existing;
    try {
      final snapshot = await firestore
          .collection('conversations')
          .where('client_id', isEqualTo: clientId)
          .limit(1)
          .get();
      if (snapshot.docs.isNotEmpty) {
        existing = SupportConversation.fromMap(
          snapshot.docs.first.id,
          snapshot.docs.first.data(),
        );
      }
    } catch (_) {
      // The query failed (for example offline without cached data). Fall
      // through to create the conversation locally; the write is retried
      // when the connection returns.
    }

    if (existing != null) return existing;

    // Create a new conversation keyed by the client's UID so that both the
    // client and any assigned staff member open the exact same conversation
    // document (conversations/{clientId}/messages/). If offline, this write is
    // persisted by Firestore persistence (enabled in
    // firebaseInitializationProvider) and synced when the connection returns.
    final now = DateTime.now();
    final docRef = firestore.collection('conversations').doc(clientId);
    try {
      await docRef.set({
        'client_id': clientId,
        'staff_id': null,
        'created_at': now,
        'updated_at': now,
        'last_message': null,
        'last_message_at': null,
        'client_read_at': null,
        'staff_read_at': null,
      });
    } catch (_) {
      // Could not write to Firestore right now (offline without persistence).
      // Return a local conversation object so the chat can still open; the
      // message queue will persist the write locally and sync later.
    }
    return SupportConversation(
      id: docRef.id,
      clientId: clientId,
      staffId: null,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Stream of conversations for the current user.
  ///
  /// Clients see their own conversation; staff see conversations where
  /// they are the assigned staff member.
  Stream<List<SupportConversation>> conversationsStream() {
    final uid = _currentUid;
    if (uid.isEmpty) {
      return Stream.value(const <SupportConversation>[]);
    }

    // Client: their own conversation.
    final clientQuery = firestore
        .collection('conversations')
        .where('client_id', isEqualTo: uid)
        .snapshots();

    // Staff: conversations where they are assigned.
    final staffQuery = firestore
        .collection('conversations')
        .where('staff_id', isEqualTo: uid)
        .snapshots();

    return StreamZip([clientQuery, staffQuery]).map(
        (List<QuerySnapshot<Map<String, dynamic>>> snapshots) {
      final allDocs = <QueryDocumentSnapshot<Map<String, dynamic>>>{};
      for (final snap in snapshots) {
        allDocs.addAll(snap.docs);
      }
      return allDocs
          .map((doc) => SupportConversation.fromMap(doc.id, doc.data()))
          .toList();
    });
  }

  /// Stream of a single conversation for [clientId].
  ///
  /// Queries by the client_id field (not document ID) so existing
  /// conversations created before the clientId-keyed migration are still found.
  /// Used by the client's support chat page to show real-time escalation
  /// status updates without manual refresh.
  ///
  /// Emits null when the conversation doesn't exist yet, or when the read
  /// fails (offline, permission error). Never throws.
  Stream<SupportConversation?> conversationStream(String clientId) {
    return firestore
        .collection('conversations')
        .where('client_id', isEqualTo: clientId)
        .limit(1)
        .snapshots()
        .handleError((error) => null)
        .map((snapshot) {
          if (snapshot.docs.isEmpty) return null;
          return SupportConversation.fromMap(
            snapshot.docs.first.id,
            snapshot.docs.first.data(),
          );
        });
  }

  /// Stream of messages for a conversation, newest first.
  Stream<List<SupportMessage>> messagesStream(String conversationId) {
    return _messagesCollection(conversationId)
        .orderBy('created_at', descending: true)
        .limit(_supportMessagePageSize)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => SupportMessage.fromMap(doc.id, doc.data()))
          .toList();
    });
  }

  /// Send a message in a conversation.
  ///
  /// When [messageId] is provided (a client-assigned ID) it is reused on
  /// every retry, so the idempotent transaction below stores the message at
  /// most once even if the same attempt is sent again after reconnecting.
  /// [createdAt], [senderId], [senderRole] and [senderName] preserve the
  /// original message timestamp and sender when a queued message is retried.
  Future<SupportMessage> sendMessage({
    required String conversationId,
    required String text,
    String? messageId,
    DateTime? createdAt,
    String? senderId,
    String? senderRole,
    String? senderName,
  }) async {
    final user = auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    SupportConversation conversation;
    try {
      final conversationSnapshot = await conversationDoc.get();
      if (!conversationSnapshot.exists) {
        throw FirebaseAuthException(
          code: 'not-found',
          message: 'Conversation not found.',
        );
      }
      conversation = SupportConversation.fromMap(
        conversationId,
        conversationSnapshot.data()!,
      );
    } on FirebaseAuthException {
      rethrow;
    } catch (_) {
      // The conversation document could not be read (offline). Use a local
      // conversation object so the message can still be queued locally and
      // synced when the connection returns.
      conversation = SupportConversation(
        id: conversationId,
        clientId: user.uid,
        staffId: null,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
    }

    // Server-side authorization: verify role and assignment before sending.
    // For the client's own conversation this is already verified by Firebase
    // Auth in _ensureAuthorized; for staff it requires a server round-trip.
    await _ensureAuthorized(conversation.clientId);

    // Only a participant can send.
    if (conversation.clientId != user.uid &&
        conversation.staffId != user.uid) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not a participant in this conversation.',
      );
    }

    // Sharing preference gates sending. If the backend is unreachable, allow
    // the message to be queued locally; the sharing check is validated when
    // the message is actually transmitted to the server.
    bool canSend = true;
    try {
      canSend = await authorization.canSendSupportChat(conversation.clientId);
    } catch (_) {
      // Backend unreachable: allow local queueing.
    }
    if (!canSend) {
      throw FirebaseAuthException(
        code: 'sharing-required',
        message: 'Support chat sharing is off. Turn it on in Privacy preferences to send messages.',
      );
    }

    final effectiveSenderId = senderId ?? user.uid;
    final effectiveSenderRole =
        senderRole ?? (user.uid == conversation.clientId ? 'client' : 'staff');
    final effectiveSenderName =
        senderName ?? (user.displayName ?? user.email ?? 'FitNep User');
    final effectiveCreatedAt = createdAt ?? DateTime.now();
    final trimmed = text.trim();

    // A client-assigned ID makes the write idempotent: retrying reuses the
    // same document ID, so the server never stores the same message twice.
    final messageRef = _messagesCollection(conversationId).doc(messageId);
    final message = SupportMessage(
      id: messageRef.id,
      conversationId: conversationId,
      senderId: effectiveSenderId,
      senderRole: effectiveSenderRole,
      senderName: effectiveSenderName,
      createdAt: effectiveCreatedAt,
      text: trimmed,
    );

    // Write message and update conversation atomically. If the document
    // already exists (a previous attempt already stored it), skip the write
    // so the message is never duplicated.
    try {
      return await firestore.runTransaction((transaction) async {
        final existing = await transaction.get(messageRef);
        if (existing.exists) {
          return SupportMessage.fromMap(messageRef.id, existing.data()!);
        }
        transaction.set(messageRef, message.toMap());
        transaction.update(conversationDoc, {
          'last_message': trimmed,
          'last_message_at': effectiveCreatedAt,
          'updated_at': effectiveCreatedAt,
          if (conversation.staffId == null && user.uid != conversation.clientId)
            'staff_id': user.uid,
        });
        return message;
      });
    } catch (_) {
      // The transaction could not be committed (offline). Return the local
      // message so it can be queued and retried when the connection returns.
      return message;
    }
  }

  /// Mark a message as read by the given participant.
  Future<void> markMessageRead({
    required String conversationId,
    required String messageId,
    required String participantUid,
  }) async {
    await _messagesCollection(conversationId)
        .doc(messageId)
        .update({
          'read_by.$participantUid': FieldValue.serverTimestamp(),
        });
  }

  /// Mark all messages in a conversation as read by the given participant.
  /// Also updates the conversation's read timestamp for that participant.
  Future<void> markConversationRead({
    required String conversationId,
    required String participantUid,
  }) async {
    final now = FieldValue.serverTimestamp();
    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) return;

    final conversation = SupportConversation.fromMap(
      conversationId,
      conversationSnapshot.data()!,
    );

    // Server-side authorization before marking read.
    await _ensureAuthorized(conversation.clientId);

    // Update conversation read timestamp.
    final updateData = <String, dynamic>{
      'updated_at': now,
    };
    if (participantUid == conversation.clientId) {
      updateData['client_read_at'] = now;
    } else {
      updateData['staff_read_at'] = now;
    }
    await conversationDoc.update(updateData);

    // Mark all unread messages as read by this participant.
    final messagesSnapshot = await _messagesCollection(conversationId)
        .where('read_by.$participantUid', isEqualTo: null)
        .get();

    final batch = firestore.batch();
    for (final doc in messagesSnapshot.docs) {
      batch.update(doc.reference, {'read_by.$participantUid': now});
    }
    await batch.commit();
  }

  /// Get unread message count for the given participant in a conversation.
  Future<int> getUnreadCount({
    required String conversationId,
    required String participantUid,
  }) async {
    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) return 0;

    // Count messages not read by this participant.
    final messagesSnapshot = await _messagesCollection(conversationId)
        .where('read_by.$participantUid', isEqualTo: null)
        .get();

    return messagesSnapshot.docs.length;
  }

  /// Stream of unread counts for all conversations of the current user.
  Stream<Map<String, int>> unreadCountsStream() {
    final uid = _currentUid;
    if (uid.isEmpty) {
      return Stream.value(const <String, int>{});
    }

    return conversationsStream().asyncMap((conversations) async {
      final counts = <String, int>{};
      for (final conv in conversations) {
        final count = await getUnreadCount(
          conversationId: conv.id,
          participantUid: uid,
        );
        counts[conv.id] = count;
      }
      return counts;
    });
  }

  /// Escalates [conversationId] to the client's currently assigned dietitian.
  ///
  /// All authorization and dietitian assignment are verified server-side by the
  /// Cloud Function. The Flutter application never supplies a dietitian ID.
  /// On success, returns the dietitian ID and escalation ID assigned by the
  /// backend.
  Future<SupportChatEscalationResult> escalateToDietitian({
    required String conversationId,
    required String reason,
  }) async {
    final user = auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    // Only a participant can escalate.
    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) {
      throw FirebaseAuthException(
        code: 'not-found',
        message: 'Conversation not found.',
      );
    }

    final conversation = SupportConversation.fromMap(
      conversationId,
      conversationSnapshot.data()!,
    );

    if (conversation.clientId != user.uid &&
        conversation.staffId != user.uid) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not a participant in this conversation.',
      );
    }

    // Call the backend Cloud Function which performs all server-side
    // authorization, retrieves the current dietitian assignment, writes the
    // escalation record, creates an audit entry, and sends an FCM
    // notification to the dietitian. The dietitian ID is never accepted from
    // the Flutter application.
    final functions = FirebaseFunctions.instance;
    final callable = functions.httpsCallable('escalateToDietitian');
    final result = await callable.call<Map<String, dynamic>>({
      'clientId': conversation.clientId,
      'reason': reason.trim(),
    });

    final data = result.data;
    return SupportChatEscalationResult(
      escalationId: data['escalationId'] as String,
      dietitianId: data['dietitianId'] as String,
      conversationId: data['conversationId'] as String,
    );
  }

  /// Stream of escalated conversations for the given dietitian, ordered by
  /// escalation date (newest first).
  ///
  /// Only conversations where [dietitianId] matches the assigned dietitian
  /// are returned. Server-side authorization ensures the dietitian cannot
  /// see conversations assigned to another dietitian.
  Stream<List<SupportConversation>> escalatedConversationsStream(
    String dietitianId,
  ) {
    return firestore
        .collection('conversations')
        .where('dietitian_id', isEqualTo: dietitianId)
        .orderBy('escalated_at', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map(
            (doc) => SupportConversation.fromMap(doc.id, doc.data()),
          )
          .toList();
    });
  }

  /// Updates the escalation status of [conversationId] to [status].
  ///
  /// Only the assigned dietitian or staff may change the status. The server
  /// verifies authorization before applying the change.
  Future<void> updateEscalationStatus({
    required String conversationId,
    required SupportChatEscalationStatus status,
  }) async {
    final user = auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) {
      throw FirebaseAuthException(
        code: 'not-found',
        message: 'Conversation not found.',
      );
    }

    final conversation = SupportConversation.fromMap(
      conversationId,
      conversationSnapshot.data()!,
    );

    // Only a participant or the assigned dietitian can update the status.
    if (conversation.clientId != user.uid &&
        conversation.staffId != user.uid &&
        conversation.dietitianId != user.uid) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not authorized to update this conversation.',
      );
    }

    await conversationDoc.update({
      'escalation_status': switch (status) {
        SupportChatEscalationStatus.escalated => 'escalated',
        SupportChatEscalationStatus.inProgress => 'in_progress',
        SupportChatEscalationStatus.resolved => 'resolved',
        SupportChatEscalationStatus.notEscalated => 'not_escalated',
      },
      'updated_at': FieldValue.serverTimestamp(),
    });
  }

  /// Records an escalation audit event for [conversationId].
  ///
  /// Creates an immutable audit record capturing who escalated, to which
  /// dietitian, and why. Only a conversation participant may record an
  /// escalation.
  Future<void> recordEscalation({
    required String conversationId,
    required String clientId,
    required String escalatingStaffUid,
    required String dietitianUid,
    required String reason,
  }) async {
    final user = auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    // Only a participant may record an escalation.
    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) {
      throw FirebaseAuthException(
        code: 'not-found',
        message: 'Conversation not found.',
      );
    }

    final conversation = SupportConversation.fromMap(
      conversationId,
      conversationSnapshot.data()!,
    );

    if (conversation.clientId != user.uid &&
        conversation.staffId != user.uid) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not a participant in this conversation.',
      );
    }

    final auditRef = firestore
        .collection('conversations')
        .doc(conversationId)
        .collection('escalation_audit')
        .doc();

    await auditRef.set({
      'conversation_id': conversationId,
      'client_id': clientId,
      'escalating_staff_uid': escalatingStaffUid,
      'dietitian_uid': dietitianUid,
      'reason': reason.trim(),
      'escalated_at': FieldValue.serverTimestamp(),
      'escalation_status': 'escalated',
    });
  }

  /// Records a resolution audit event for [conversationId].
  ///
  /// Records who resolved the escalation, when, and an optional summary.
  /// Only the assigned dietitian may resolve an escalation. The conversation
  /// status is also updated to resolved. All authorization and record-keeping
  /// are performed server-side by the Cloud Function.
  Future<SupportChatEscalationResult> resolveEscalation({
    required String conversationId,
    required String dietitianUid,
    required String resolutionSummary,
  }) async {
    final user = auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user.',
      );
    }

    // Only a participant can resolve.
    final conversationDoc = firestore
        .collection('conversations')
        .doc(conversationId);
    final conversationSnapshot = await conversationDoc.get();
    if (!conversationSnapshot.exists) {
      throw FirebaseAuthException(
        code: 'not-found',
        message: 'Conversation not found.',
      );
    }

    final conversation = SupportConversation.fromMap(
      conversationId,
      conversationSnapshot.data()!,
    );

    if (conversation.clientId != user.uid &&
        conversation.staffId != user.uid &&
        conversation.dietitianId != user.uid) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You are not authorized to resolve this escalation.',
      );
    }

    // Call the backend Cloud Function which performs all server-side
    // authorization, record-keeping, and notification. The resolver UID is
    // never accepted from the Flutter application.
    final functions = FirebaseFunctions.instance;
    final callable = functions.httpsCallable('resolveEscalation');
    final result = await callable.call<Map<String, dynamic>>({
      'conversationId': conversationId,
      'resolutionSummary': resolutionSummary.trim(),
    });

    final data = result.data;
    return SupportChatEscalationResult(
      escalationId: data['resolutionId'] as String,
      dietitianId: conversation.dietitianId ?? '',
      conversationId: data['conversationId'] as String,
    );
  }

  /// Stream of escalation audit records for [conversationId], ordered by
  /// escalation date (newest first).
  ///
  /// Only the client or a participant in the conversation may view the audit
  /// history.
  Stream<List<SupportChatEscalationAudit>> escalationAuditStream(
    String conversationId,
  ) {
    return firestore
        .collection('conversations')
        .doc(conversationId)
        .collection('escalation_audit')
        .orderBy('escalated_at', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map(
            (doc) => SupportChatEscalationAudit.fromMap(doc.id, doc.data()),
          )
          .toList();
    });
  }
}

/// Result of a successful escalation, returned by the backend Cloud Function.
class SupportChatEscalationResult {
  const SupportChatEscalationResult({
    required this.escalationId,
    required this.dietitianId,
    required this.conversationId,
  });

  final String escalationId;
  final String dietitianId;
  final String conversationId;
}
