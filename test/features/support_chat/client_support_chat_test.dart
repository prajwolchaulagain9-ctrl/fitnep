import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/model/support_chat/support_chat_attachment_draft.dart';
import 'package:fitnep/model/support_chat/support_chat_message.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/support_chat/support_chat_attachment_picker.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/repo/support_chat/support_chat_voice_recorder.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_voice_player.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/client/pages/client_staff_support_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/shared/photo_preview.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_reply.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_file_card.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/support_chat/support_chat_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../support/support_chat_server.dart';

const _input = Key('client_chat_input');
const _send = Key('client_chat_send');
const _attachments = Key('client_chat_attachments');
const _camera = Key('client_chat_camera');
const _emergency = Key('client_chat_emergency');
const _sharingOff = Key('client_chat_sharing_off');

FakeSupportChatServer _clientServer() => FakeSupportChatServer(
  senderId: 'asha',
  senderRole: 'client',
  senderName: 'Asha Sharma',
);

class _AttachmentPicker extends SupportChatAttachmentPicker {
  _AttachmentPicker({this.cameraAvailable = true, this.cameraPhoto})
    : super(ImagePicker());

  final bool cameraAvailable;
  final String? cameraPhoto;
  final choices = <SupportChatAttachmentSource>[];

  @override
  bool get supportsCamera => cameraAvailable;

  @override
  Future<SupportChatAttachmentDraft?> pick(
    SupportChatAttachmentSource source,
  ) async {
    choices.add(source);
    final name = switch (source) {
      SupportChatAttachmentSource.photos => 'Meal.png',
      SupportChatAttachmentSource.camera => cameraPhoto,
      SupportChatAttachmentSource.pdf => 'Care notes.pdf',
    };
    if (name == null) return null;
    final pdf = source == SupportChatAttachmentSource.pdf;
    return SupportChatAttachmentDraft(
      fileName: name,
      contentType: pdf ? 'application/pdf' : 'image/png',
      bytes: pdf
          ? Uint8List.fromList(utf8.encode('%PDF-1.4'))
          : base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=',
            ),
      requestId: 'attachment-test-${choices.length}',
    );
  }
}

class _VoiceRecorder extends Fake implements SupportChatVoiceRecorder {
  var closed = false;

  @override
  Future<void> start() async {}

  @override
  Future<SupportChatAttachmentDraft> finish() async =>
      SupportChatAttachmentDraft(
        fileName: 'Voice message.wav',
        contentType: 'audio/wav',
        bytes: Uint8List(48),
        requestId: 'voice-test-unique-1',
      );

  @override
  Future<void> dispose() async => closed = true;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const attachmentDetails = {
    'file_name': 'Care notes.pdf',
    'content_type': 'application/pdf',
    'size_bytes': 510,
  };
  final attachmentMessage = {
    ...chatText(
      'attachment-1',
      'Unused text',
      sender: 'staff-1',
      role: 'staff',
    ),
    'type': 'attachment',
    'attachment': attachmentDetails,
  }..remove('text');

  test(
    'chat history parses text, meal photos, and file metadata together',
    () async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              chatText('m1', 'Here is the plan'),
              chatPhoto('meal-1'),
              attachmentMessage,
            ],
            'older-page',
          ),
        };
      final page = await server.repository.history('asha', viewerId: 'asha');
      expect(page.nextBefore, 'older-page');
      expect(
        server.requests.single.queryParameters['include_attachments'],
        'true',
      );
      expect(page.messages[0].text, 'Here is the plan');
      expect(page.messages[1].photoRecordId, 'meal-1');
      expect(page.messages[1].attachment, isNull);
      final message = page.messages[2];
      expect(message.id, 'attachment-1');
      expect(message.fromClient, isFalse);
      expect(message.attachment?.fileName, 'Care notes.pdf');
      expect(message.attachment?.contentType, 'application/pdf');
      expect(message.attachment?.sizeBytes, 510);
      expect(message.photoRecordId, isNull);
    },
  );

  test(
    'sends a PDF as raw bytes with a UTF-8 file name for assigned staff',
    () async {
      final staff = FakeSupportChatServer();
      final draft = SupportChatAttachmentDraft(
        fileName: 'सुझाव.pdf',
        contentType: 'application/pdf',
        bytes: Uint8List.fromList(utf8.encode('%PDF-1.4')),
        requestId: 'pdf-upload-test-1',
      );
      final message = await staff.repository.sendAttachment(
        'asha',
        viewerId: 'staff-1',
        draft: draft,
      );
      final request = staff.requests.single;
      expect(request.path, 'support-chat/asha/attachments');
      expect(request.contentType, 'application/pdf');
      expect(
        request.headers['X-FitNep-File-Name'],
        Uri.encodeComponent('सुझाव.pdf'),
      );
      expect(request.extra[ApiClient.expectedAccountUid], 'staff-1');
      expect(request.data, draft.bytes);
      expect(message.attachment?.fileName, 'सुझाव.pdf');
    },
  );

  test('attachment messages reject missing and invalid metadata', () {
    for (final details in [
      null,
      {...attachmentDetails, 'file_name': ' '},
      {...attachmentDetails, 'size_bytes': 0},
      {...attachmentDetails, 'size_bytes': '510'},
    ]) {
      expect(
        () => SupportChatMessage.fromJson({
          ...attachmentMessage,
          'attachment': details,
        }),
        throwsFormatException,
      );
    }
  });

  test(
    'retries a voice upload with the same draft when confirmation fails',
    () async {
      final hold = Completer<void>();
      final firstUpload = Completer<void>();
      final server = _clientServer()
        ..attachmentStatus = 503
        ..attachmentCode = 'attachment-storage-unavailable'
        ..saveAttachmentBeforeError = true
        ..holdNextAttachment = hold;
      final draft = await _VoiceRecorder().finish();
      final sending = server.repository.sendAttachment(
        'asha',
        viewerId: 'asha',
        draft: draft,
        onProgress: (_) {
          if (!firstUpload.isCompleted) firstUpload.complete();
        },
      );
      await firstUpload.future.timeout(const Duration(seconds: 3));
      expect(server.attachments, hasLength(1));
      server.attachmentStatus = 200;
      hold.complete();
      final message = await sending;
      expect(message.attachment?.isVoice, isTrue);
      expect(server.attachments, hasLength(1));
      expect(server.requests, hasLength(2));
      for (final request in server.requests) {
        expect(request.headers['X-FitNep-Upload-Id'], draft.requestId);
        expect(request.data, draft.bytes);
      }
    },
  );

  test(
    'reports missing attachment storage without retrying the upload',
    () async {
      final server = _clientServer()
        ..attachmentStatus = 503
        ..attachmentCode = 'attachment-storage-not-configured';
      await expectLater(
        server.repository.sendAttachment(
          'asha',
          viewerId: 'asha',
          draft: await _VoiceRecorder().finish(),
        ),
        throwsA(
          isA<SupportChatFailure>().having(
            (error) => error.message,
            'message',
            contains('storage is not set up'),
          ),
        ),
      );
      expect(server.requests, hasLength(1));
    },
  );

  testWidgets('the client reads staff replies and sends a message', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: (
          [
            chatText('m1', 'Is tea allowed?'),
            chatText(
              'm2',
              'Yes, without sugar.',
              sender: 'staff-1',
              role: 'staff',
              name: 'Hari',
            ),
          ],
          null,
        ),
      };
    await _open(tester, server);
    expect(find.text('Hari · Staff'), findsOneWidget);
    expect(find.text('Quick replies'), findsOneWidget);
    expect(find.text('Suggested replies'), findsNothing);
    expect(find.byTooltip('Sent'), findsOneWidget);
    expect(find.textContaining('coming soon'), findsNothing);

    await tester.enterText(find.byKey(_input), ' Thank you ');
    await tester.pump();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(server.sent.single['text'], 'Thank you');
    expect(find.text('Thank you'), findsOneWidget);
    // The newest message is last, above the notice and the message box.
    double y(Finder finder) => tester.getTopLeft(finder).dy;
    expect(
      y(find.text('Is tea allowed?')),
      lessThan(y(find.text('Yes, without sugar.'))),
    );
    expect(
      y(find.text('Yes, without sugar.')),
      lessThan(y(find.text('Thank you'))),
    );
    expect(y(find.text('Thank you')), lessThan(y(find.byKey(_emergency))));
    expect(y(find.byKey(_emergency)), lessThan(y(find.byKey(_input))));
    // Only this client's own conversation is ever asked for.
    expect(server.requests.map((request) => request.path).toSet(), {
      'support-chat/asha',
      'support-chat/asha/messages',
      'support-chat/asha/escalation',
      'support-chat/asha/receipts',
    });
  });

  testWidgets(
    'picks photos and PDFs with cancel and removal while keeping the text draft',
    (tester) async {
      final server = _clientServer();
      final picker = _AttachmentPicker();
      await _open(tester, server, attachmentPicker: picker);
      const draft = 'नमस्ते 👋\nHere are my notes';
      final input = find.byKey(_input);
      String text() => tester.widget<TextField>(input).controller!.text;
      Future<void> tap(Finder control) async {
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tester.enterText(input, draft);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tap(find.byKey(_attachments));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byTooltip('Show keyboard'), findsOneWidget);

      // The camera picker was canceled. The tray and draft remain available.
      await tap(find.text('Camera'));
      expect(find.text('Photos'), findsOneWidget);
      expect(text(), draft);
      await tap(find.text('Photos'));
      expect(find.text('Meal.png'), findsOneWidget);
      expect(find.text('Photos'), findsNothing);
      expect(text(), draft);
      expect(find.byTooltip('Preview attachment'), findsOneWidget);
      await tap(find.byTooltip('Remove attachment'));
      expect(find.text('Meal.png'), findsNothing);

      await tap(find.byKey(_attachments));
      await tap(find.text('Files'));
      expect(find.text('Care notes.pdf'), findsOneWidget);
      expect(text(), draft);
      expect(picker.choices, [
        SupportChatAttachmentSource.camera,
        SupportChatAttachmentSource.photos,
        SupportChatAttachmentSource.pdf,
      ]);
      expect(server.sent, isEmpty);

      await tap(find.byTooltip('Remove attachment'));
      await tap(find.byKey(_attachments));
      await tap(find.byTooltip('Show keyboard'));
      expect(tester.testTextInput.isVisible, isTrue);
      expect(text(), draft);
      await tap(find.byKey(_send));
      expect(server.sent.single['text'], draft);
    },
  );

  testWidgets(
    'previews, retries and opens a protected attachment without sending the text draft',
    (tester) async {
      final server = _clientServer()
        ..attachmentStatus = 503
        ..saveAttachmentBeforeError = true;
      final hold = Completer<void>();
      server.holdNextAttachment = hold;
      await _open(tester, server, attachmentPicker: _AttachmentPicker());
      const draft = 'This is a separate message 👋';
      Future<void> tap(Finder control) async {
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byKey(_input), draft);
      await tap(find.byKey(_attachments));
      await tap(find.text('Photos'));
      await tap(find.byTooltip('Preview attachment'));
      expect(find.byType(PhotoPreview), findsOneWidget);
      expect(server.attachments, isEmpty);

      await tester.tap(find.text('Send attachment'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      final progress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(progress.value, closeTo(.5, .01));
      expect(find.text('Sending attachment…'), findsOneWidget);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Retry upload'), findsOneWidget);
      expect(server.attachments, hasLength(1));

      server.attachmentStatus = 200;
      await tap(find.text('Retry upload'));
      expect(find.byType(PhotoPreview), findsNothing);
      final inlinePhoto = find.byType(SupportChatInlinePhoto);
      expect(inlinePhoto, findsOneWidget);
      expect(
        find.descendant(of: inlinePhoto, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(find.byKey(_input)).controller!.text,
        draft,
      );
      expect(server.sent, isEmpty);
      expect(server.attachments, hasLength(1));
      final uploads = server.requests
          .where((r) => r.method == 'POST' && r.path.endsWith('/attachments'))
          .toList();
      expect(uploads, hasLength(3));
      for (final upload in uploads.skip(1)) {
        expect(
          upload.headers['X-FitNep-Upload-Id'],
          uploads.first.headers['X-FitNep-Upload-Id'],
        );
        expect(upload.data, uploads.first.data);
      }
      expect(uploads.first.extra[ApiClient.expectedAccountUid], 'asha');

      await tap(find.byTooltip('Open Meal.png'));
      expect(find.byType(PhotoPreview), findsOneWidget);
      expect(
        server.requests.last.path,
        'support-chat/asha/attachments/${server.attachments.keys.single}',
      );
      expect(server.requests.last.extra[ApiClient.expectedAccountUid], 'asha');
      await tap(find.byTooltip('Close'));
      expect(inlinePhoto, findsOneWidget);

      server.downloadStatus = 403;
      server.downloadCode = 'support-chat-sharing-required';
      await tap(find.byTooltip('Open Meal.png'));
      expect(find.byType(PhotoPreview), findsNothing);
      expect(find.text('Could not open the attachment'), findsOneWidget);
      expect(
        find.text(
          'Turn on Support Chat in Privacy preferences to open attachments.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'only visible incoming messages are marked and sent updates to seen',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              chatText(
                'offscreen',
                'Earlier staff reply',
                sender: 'staff',
                role: 'staff',
              ),
              for (var index = 0; index < 22; index++)
                chatText('old-$index', 'Earlier message $index'),
              chatText('outgoing', 'My recent message'),
              chatText(
                'visible',
                'Latest staff reply',
                sender: 'staff',
                role: 'staff',
              ),
            ],
            null,
          ),
        };
      await _open(tester, server);
      final receipts = server.requests.where(
        (request) => request.path.endsWith('/receipts'),
      );
      expect(receipts.first.data['read_ids'], ['visible']);
      final bubble = find.byKey(const ValueKey('outgoing'));
      expect(
        find.descendant(of: bubble, matching: find.byTooltip('Sent')),
        findsOneWidget,
      );

      server.seenByRecipient.add('outgoing');
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: bubble, matching: find.byTooltip('Seen')),
        findsOneWidget,
      );
      expect(receipts.last.data['read_ids'], isEmpty);
    },
  );

  testWidgets(
    'records, previews and sends a voice message as a private attachment',
    (tester) async {
      final server = _clientServer();
      final recorder = _VoiceRecorder();
      await _open(tester, server, voiceRecorder: recorder);
      await tester.tap(find.byTooltip('Record voice message'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Recording ·'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(recorder.closed, isTrue);
      expect(server.attachments, isEmpty);

      await tester.tap(find.byTooltip('Preview attachment'));
      await tester.pumpAndSettle();
      expect(find.text('Preview voice message'), findsOneWidget);
      expect(find.byType(SupportChatVoicePlayer), findsOneWidget);
      await tester.tap(find.text('Send voice message'));
      await tester.pumpAndSettle();
      expect(server.attachments.values.single.contentType, 'audio/wav');
      expect(find.text('Listen to recording'), findsOneWidget);
    },
  );

  testWidgets('camera shortcut picks a photo for preview', (tester) async {
    final server = _clientServer();
    final picker = _AttachmentPicker(cameraPhoto: 'Camera photo.png');
    await _open(tester, server, attachmentPicker: picker);

    await tester.tap(find.byKey(_camera));
    await tester.pumpAndSettle();

    expect(picker.choices, [SupportChatAttachmentSource.camera]);
    expect(find.text('Camera photo.png'), findsOneWidget);
    expect(find.byKey(_camera), findsNothing);
    expect(find.byTooltip('Preview attachment'), findsOneWidget);
    expect(server.attachments, isEmpty);
    expect(server.sent, isEmpty);
  });

  testWidgets('camera shortcut is hidden on unsupported platforms', (
    tester,
  ) async {
    await _open(
      tester,
      _clientServer(),
      attachmentPicker: _AttachmentPicker(cameraAvailable: false),
    );
    expect(find.byKey(_camera), findsNothing);
    expect(find.byKey(_input), findsOneWidget);
    expect(find.byKey(_attachments), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'the ${mode.name} composer and tray fit at 320 px and 2x text',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _open(
          tester,
          _clientServer(),
          mode: mode,
          textScale: 2,
          attachmentPicker: _AttachmentPicker(),
        );
        final input = find.byKey(_input);
        final camera = find.byKey(_camera);
        final record = find.byTooltip('Record voice message');
        expect(camera.hitTestable(), findsOneWidget);
        expect(record.hitTestable(), findsOneWidget);
        final emptyInput = tester.getRect(input);
        expect(tester.getRect(camera).left, greaterThan(emptyInput.right));
        expect(tester.getSize(camera).shortestSide, greaterThanOrEqualTo(48));

        await tester.enterText(input, 'Hello 👋');
        await tester.pumpAndSettle();
        expect(camera, findsNothing);
        expect(record, findsNothing);
        expect(tester.getSize(input).width, greaterThan(emptyInput.width));
        final sendFinder = find.byKey(_send);
        expect(sendFinder.hitTestable(), findsOneWidget);
        final send = tester.widget<IconButton>(sendFinder);
        final colors = Theme.of(tester.element(input)).colorScheme;
        expect(
          send.style!.backgroundColor!.resolve({}),
          mode == ThemeMode.dark ? const Color(0xFF6FB591) : colors.primary,
        );

        await tester.enterText(input, '');
        await tester.pumpAndSettle();
        expect(camera.hitTestable(), findsOneWidget);
        expect(record.hitTestable(), findsOneWidget);

        await tester.tap(find.byKey(_attachments));
        await tester.pumpAndSettle();
        for (final label in ['Photos', 'Camera', 'Files']) {
          expect(find.text(label).hitTestable(), findsOneWidget);
        }
        await tester.tap(find.byKey(_input));
        await tester.pumpAndSettle();
        expect(find.text('Files'), findsNothing);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'swiping a message starts a quoted reply and preserves the draft',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              chatText(
                'original',
                'Please bring your notes',
                sender: 'staff-1',
                role: 'staff',
              ),
            ],
            null,
          ),
        };
      await _open(tester, server);
      await tester.enterText(find.byKey(_input), 'I will');
      await tester.pumpAndSettle();

      final bubble = find.byKey(const ValueKey('original'));
      await tester.drag(bubble, const Offset(28, 0));
      await tester.pumpAndSettle();
      expect(find.byType(SupportChatQuote), findsNothing);
      await tester.drag(
        find.text('Please bring your notes'),
        const Offset(95, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Cancel reply'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(_input)).controller!.text,
        'I will',
      );

      await tester.tap(find.byKey(_send));
      await tester.pumpAndSettle();
      expect(server.sent.single['reply_to_message_id'], 'original');
      expect(find.byTooltip('Cancel reply'), findsNothing);
      expect(find.byType(SupportChatQuote), findsOneWidget);
      expect(find.text('Please bring your notes'), findsNWidgets(2));
    },
  );

  testWidgets('a long press opens message actions and keeps the reply draft', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: (
          [
            chatText(
              'incoming',
              'Please bring your notes',
              sender: 'staff',
              role: 'staff',
            ),
          ],
          null,
        ),
      };
    await _open(tester, server);
    await tester.enterText(find.byKey(_input), 'I will');
    await tester.longPress(find.text('Please bring your notes'));
    await tester.pumpAndSettle();
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Delete for me'), findsOneWidget);
    expect(find.text('Delete for everyone'), findsNothing);
    expect(find.text('Edit message'), findsNothing);
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Cancel reply'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(_input)).controller!.text,
      'I will',
    );
  });

  testWidgets(
    'seen messages can be deleted privately, and the client never asks for '
    'the escalation events',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              {
                ...chatText('own', 'A message I sent'),
                'seen_by_recipient': true,
              },
            ],
            null,
          ),
        };
      await _open(tester, server);
      await tester.longPress(find.text('A message I sent'));
      await tester.pumpAndSettle();
      expect(find.text('Copy message'), findsOneWidget);
      expect(find.text('Delete for me'), findsOneWidget);
      expect(find.text('Delete for everyone'), findsNothing);
      expect(
        server.requests.where((request) => request.path.endsWith('/audit')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'a recently sent unseen message can be edited or deleted for me only',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              {
                ...chatText('own', 'A new message'),
                'created_at': DateTime.now().toUtc().toIso8601String(),
              },
            ],
            null,
          ),
        };
      await _open(tester, server);
      await tester.longPress(find.text('A new message'));
      await tester.pumpAndSettle();
      expect(find.text('Edit message'), findsOneWidget);
      expect(find.text('Delete for me'), findsOneWidget);
      expect(find.text('Delete for everyone'), findsNothing);
      await tester.tap(find.text('Edit message'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'A new message'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save edit'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField), 'An edited message');
      await tester.pump();
      await tester.tap(find.text('Save edit'));
      await tester.pumpAndSettle();
      expect(find.text('An edited message'), findsOneWidget);
      expect(find.textContaining('Edited ·'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(_input)).controller!.text, '');

      await tester.longPress(find.text('An edited message'));
      await tester.pumpAndSettle();
      expect(find.text('Delete for everyone'), findsNothing);
      await tester.tap(find.text('Delete for me'));
      await tester.pumpAndSettle();
      expect(
        find.text('This removes the message from your chat only.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for me'));
      await tester.pumpAndSettle();
      expect(find.text('An edited message'), findsNothing);
      final updates = server.requests.where(
        (request) => request.method == 'PATCH',
      );
      expect(updates.map((request) => request.data), [
        {'action': 'edit', 'text': 'An edited message'},
        {'action': 'hide'},
      ]);
    },
  );

  testWidgets(
    'an open chat refreshes when a sent message is removed elsewhere',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [chatText('removed', 'Original'), chatText('newer', 'Still here')],
            null,
          ),
        };
      await _open(tester, server);
      server.pages[null] = ([chatText('newer', 'Still here')], null);
      server.visibilityRevision++;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Original'), findsNothing);
      expect(find.text('Still here'), findsOneWidget);
    },
  );

  testWidgets('PDF messages show a document card with file details', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([attachmentMessage], null),
      };
    await _open(tester, server);
    final card = find.byType(SupportChatFileCard);
    expect(
      find.descendant(of: card, matching: find.text('Care notes.pdf')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('510 B · PDF')),
      findsOneWidget,
    );
    expect(
      server.requests.where(
        (request) => request.path.contains('/attachments/'),
      ),
      isEmpty,
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('a client can insert a question or reply in ${mode.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = _clientServer()
        ..pages = {
          null: (
            [
              chatText(
                'staff-message',
                'How can we help?',
                sender: 'staff',
                role: 'staff',
              ),
            ],
            null,
          ),
        };
      await _open(tester, server, mode: mode, textScale: 2);

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tester.longPress(find.text('How can we help?'));
      await tester.pumpAndSettle();
      await tap(find.text('Reply'));
      final input = find.byKey(_input);
      final field = tester.widget<TextField>(input);
      final controller = field.controller!;
      await tester.enterText(input, 'Hi there');
      controller.selection = const TextSelection.collapsed(offset: 3);
      await tester.pumpAndSettle();
      await tap(find.text('Quick replies'));
      expect(find.text('Questions'), findsOneWidget);
      expect(find.text('Suggested replies'), findsOneWidget);
      expect(find.text('Browse all'), findsNothing);

      final (title, text) = mode == ThemeMode.light
          ? ('Swap a meal', 'Can I swap a meal in my plan?')
          : ('Thanks', 'Thanks for the update!');
      await tap(find.widgetWithText(ActionChip, title));
      expect(controller.text, 'Hi $text there');
      expect(field.focusNode!.hasFocus, isTrue);
      expect(find.byTooltip('Cancel reply'), findsOneWidget);
      expect(server.sent, isEmpty);
      final caret = controller.selection.extentOffset;
      expect(caret, 'Hi $text'.length);
      const detail = ' I’ll send a photo.';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: controller.text.replaceRange(caret, caret, detail),
          selection: TextSelection.collapsed(offset: caret + detail.length),
        ),
      );
      await tester.pumpAndSettle();
      await tap(find.byKey(_send));
      expect(server.sent.single['text'], 'Hi $text$detail there');
      expect(server.sent.single['reply_to_message_id'], 'staff-message');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('before the first published plan the chat is locked', (
    tester,
  ) async {
    final server = _clientServer()..locked = true;
    await _open(tester, server);
    expect(find.byKey(const Key('client_chat_locked')), findsOneWidget);
    expect(find.text(SupportChatScreenText.lockedTitle), findsOneWidget);
    expect(find.text(SupportChatScreenText.lockedMessage), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Quick replies'), findsNothing);
    expect(server.historyReads, 0);
  });

  testWidgets('with sharing off the client can read but not write', (
    tester,
  ) async {
    final server = _clientServer()
      ..canSend = false
      ..pages = {
        null: ([chatText('m1', 'Earlier message')], null),
      };
    await _open(tester, server);
    expect(find.text('Earlier message'), findsOneWidget);
    expect(find.byKey(_sharingOff), findsOneWidget);
    expect(find.byKey(_attachments), findsNothing);
    expect(find.text(SupportChatScreenText.sharingOff), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Quick replies'), findsNothing);
    // The emergency notice stays.
    expect(find.byKey(_emergency), findsOneWidget);

    // Turning it on in Privacy preferences opens the message box on return.
    await tester.tap(find.text(SupportChatScreenText.openPrivacyPreferences));
    await tester.pumpAndSettle();
    expect(find.text('privacy page'), findsOneWidget);
    server.canSend = true;
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byKey(_sharingOff), findsNothing);
    expect(find.byKey(_input), findsOneWidget);
  });

  testWidgets('sharing turned off elsewhere keeps the history', (tester) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'Earlier message')], null),
      }
      ..sendStatus = 403
      ..sendCode = 'support-chat-sharing-required';
    await _open(tester, server);
    await tester.enterText(find.byKey(_input), 'Hello');
    await tester.pump();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(find.text('Earlier message'), findsOneWidget);
    expect(find.byKey(_sharingOff), findsOneWidget);
    expect(find.byKey(_input), findsNothing);
  });

  testWidgets('the emergency details open only when tapped', (tester) async {
    await _open(tester, _clientServer());
    expect(find.text(SupportChatScreenText.emergencyNotice), findsOneWidget);
    expect(find.text(SupportChatScreenText.emergencyTitle), findsNothing);
    await tester.tap(find.byKey(_emergency));
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.emergencyTitle), findsOneWidget);
    expect(find.text(SupportChatScreenText.emergencyMessage), findsOneWidget);
    await tester.tap(find.text('I understand'));
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.emergencyTitle), findsNothing);
  });

  testWidgets('photos open the client’s own preview and are added on Meals', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatPhoto('photo-1')], null),
      };
    await _open(tester, server);
    await tester.tap(find.text('View meal photo'));
    await tester.pumpAndSettle();
    expect(find.text('photo photo-1'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('client_chat_photo')));
    await tester.pumpAndSettle();
    expect(find.text('meals page'), findsOneWidget);
    server.pages = {
      null: ([chatPhoto('photo-1'), chatPhoto('photo-2')], null),
    };
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('View meal photo'), findsNWidgets(2));
  });

  testWidgets('a meal photo is deleted for me only, and the others stay', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatPhoto('photo-1'), chatPhoto('photo-2')], null),
      };
    await _open(tester, server);
    // The chat is built from the newest message up.
    await tester.longPress(find.text('View meal photo').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete for everyone'), findsNothing);
    await tester.tap(find.text('Delete for me'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete for me'));
    await tester.pumpAndSettle();
    final change = server.requests.singleWhere(
      (request) => request.method == 'PATCH',
    );
    expect(change.path, endsWith('/messages/message-of-photo-2'));
    expect(change.data, {'action': 'hide'});
    await tester.tap(find.text('View meal photo'));
    await tester.pumpAndSettle();
    expect(find.text('photo photo-1'), findsOneWidget);
  });

  testWidgets('Staff Support reuses saved chat and queues text offline', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'Previously saved')], null),
      };
    final container = await _open(tester, server, dashboardEntry: true);
    expect(find.text('Staff Support'), findsOneWidget);
    expect(find.text('Previously saved'), findsOneWidget);
    expect(find.byTooltip('Record voice message'), findsOneWidget);

    final connection = container.read(connectionStatusProvider.notifier);
    connection.reportFailure();
    await tester.enterText(find.byKey(_input), 'Queued from this screen 👋');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();

    expect(server.sent, isEmpty);
    expect(find.text('Waiting for connection'), findsOneWidget);
    expect(find.text('Queued from this screen 👋'), findsOneWidget);

    connection.reportSuccess();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    expect(server.sent.single['text'], 'Queued from this screen 👋');
    expect(find.text('Waiting for connection'), findsNothing);
    expect(find.text('Queued from this screen 👋'), findsOneWidget);
  });

  testWidgets('a message shows a clock until the server confirms it', (
    tester,
  ) async {
    final server = _clientServer();
    await _open(tester, server);
    final hold = server.holdNextSend = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });

    await tester.enterText(find.byKey(_input), 'Hi');
    await tester.pump();
    await tester.tap(find.byKey(_send));
    await tester.pump();

    final clock = find.byTooltip('Sending message');
    expect(clock, findsOneWidget);
    expect(find.text('Sending…'), findsNothing);
    expect(find.byTooltip('Sent'), findsNothing);

    hold.complete();
    await tester.pumpAndSettle();
    expect(clock, findsNothing);
    expect(find.byTooltip('Sent'), findsOneWidget);
  });

  testWidgets('receives a new message without reopening the thread', (
    tester,
  ) async {
    final server = _clientServer();
    await _open(tester, server);
    server.pages[null] = (
      [chatText('staff-reply', 'New reply', sender: 'staff', role: 'staff')],
      null,
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('New reply'), findsOneWidget);
  });

  testWidgets('length is counted as the server counts it', (tester) async {
    final server = _clientServer();
    await _open(tester, server);
    IconButton button() => tester.widget(find.byKey(_send));
    await tester.enterText(find.byKey(_input), 'a' * 2000);
    await tester.pump();
    expect(button().onPressed, isNotNull);
    await tester.enterText(find.byKey(_input), 'a' * 2001);
    await tester.pump();
    expect(button().onPressed, isNull);
    expect(find.textContaining('2,001 of 2,000'), findsOneWidget);
    // One family emoji looks like one character but is five code points.
    await tester.enterText(find.byKey(_input), '👨‍👩‍👧' * 500);
    await tester.pump();
    expect(button().onPressed, isNull);
    expect(server.sent, isEmpty);
    expect(supportChatMessageLength(' 👨‍👩‍👧 '), 5);
  });

  testWidgets('a failed refresh keeps the client’s own messages', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'My message')], null),
      };
    await _open(tester, server);
    server.historyStatus = 500;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('My message'), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('message bubbles fit their text in ${mode.name} mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const short = 'Hi';
      final long = 'This message wraps to several lines. ' * 4;
      await _open(
        tester,
        _clientServer()
          ..pages = {
            null: ([chatText('short', short), chatText('long', long)], null),
          },
        mode: mode,
      );

      Rect bubbleFor(String text) => tester.getRect(
        find.ancestor(
          of: find.text(text),
          matching: find.byType(SupportChatSwipeReply),
        ),
      );
      final shortBubble = bubbleFor(short);
      final longBubble = bubbleFor(long);
      final shortTick = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('short')),
          matching: find.byTooltip('Sent'),
        ),
      );
      final shortText = tester.getRect(find.text(short));
      expect(shortText.right, lessThan(shortTick.left));
      expect(shortTick.top, lessThan(shortText.bottom));
      expect(shortBubble.width, lessThan(longBubble.width));
      expect(longBubble.width, lessThan(320));
      expect(shortBubble.right, longBubble.right);
      expect(shortBubble.height, lessThan(longBubble.height));
      expect(tester.takeException(), isNull);
    });

    for (final canSend in [true, false]) {
      testWidgets('fits 320 px at 2x text with a keyboard '
          '(${mode.name}, canSend $canSend)', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.reset);
        await _open(
          tester,
          _clientServer()
            ..canSend = canSend
            ..pages = {
              null: ([chatText('m1', 'A longer message ' * 8)], null),
            },
          mode: mode,
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        if (canSend) {
          await tester.enterText(find.byKey(_input), 'Line\n' * 6);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(_send).hitTestable(), findsOneWidget);
        }
      });
    }
  }

  testWidgets('shows the client why a concern was shared and what is visible', (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'Breakfast makes me unwell')], null),
      }
      ..escalation = {
        'client_id': 'asha',
        'client_name': 'Asha Sharma',
        'escalated_at': '2026-12-15T04:00:00.000Z',
        'status': 'in_progress',
        'reason': 'Unwell after breakfast.',
        'shared_message_count': 1,
      };
    await _open(tester, server);
    final shared = find.byKey(const Key('chat_shared_with_dietitian'));
    await tester.tap(shared);
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.sharedReasonTitle), findsOneWidget);
    expect(find.text('Unwell after breakfast.'), findsOneWidget);
    expect(find.text('1 message was selected.'), findsOneWidget);
    expect(find.text(SupportChatScreenText.sharedOpen), findsOneWidget);
    expect(find.byKey(const Key('chat_escalate_concern')), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    server.escalation!['status'] = 'closed';
    await tester.tap(find.byTooltip('Refresh chat'));
    await tester.pumpAndSettle();
    await tester.tap(shared);
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text(SupportChatScreenText.sharedEnded), findsOneWidget);
    expect(find.text(SupportChatScreenText.sharedOpen), findsNothing);
  });

  testWidgets('asks the client to review the new sharing terms in the chat', (
    tester,
  ) async {
    final server = _clientServer()
      ..consentUpdateRequired = true
      ..pages = {
        null: (
          [chatText('m1', 'An answer', sender: 'd1', role: 'dietitian')],
          null,
        ),
      }
      ..escalation = {
        'client_id': 'asha',
        'client_name': 'Asha Sharma',
        'escalated_at': '2026-12-15T04:00:00.000Z',
        'status': 'in_progress',
        'reason': 'Unwell after breakfast.',
      };
    await _open(tester, server);
    final notice = find.byKey(const Key('client_chat_consent_update'));
    expect(notice, findsOneWidget);
    expect(find.text(SupportChatScreenText.consentUpdate), findsOneWidget);
    expect(
      find.text(SupportChatScreenText.consentUpdateAction),
      findsOneWidget,
    );
    // The chat with support staff goes on.
    expect(find.byKey(_input), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat_shared_with_dietitian')));
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.sharedPaused), findsOneWidget);
    expect(find.text(SupportChatScreenText.sharedOpen), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    server.consentUpdateRequired = false;
    await tester.tap(find.byTooltip('Refresh chat'));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('the consent notice fits 320 px at 2x text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _open(
      tester,
      _clientServer()..consentUpdateRequired = true,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  });

  group('requests that overlap', () {
    const target = (clientId: 'asha', viewerId: 'staff-1');
    Future<(ProviderContainer, SupportChatController)> start(
      FakeSupportChatServer server,
    ) async {
      final container = ProviderContainer(
        overrides: [
          supportChatRepositoryProvider.overrideWithValue(server.repository),
        ],
      );
      addTearDown(container.dispose);
      final provider = supportChatControllerProvider(target);
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      return (container, container.read(provider.notifier));
    }

    List<String> shown(ProviderContainer container) => [
      for (final message
          in container
              .read(supportChatControllerProvider(target))
              .requireValue
              .messages)
        message.id,
    ];

    test('a slow earlier refresh never hides a sent message', () async {
      final server = FakeSupportChatServer();
      final (container, chat) = await start(server);
      final hold = server.holdNextHistory = Completer<void>();
      final slow = chat.refresh();
      await Future<void>.delayed(Duration.zero);
      await chat.send('Hello', requestId: 'request-0000000001');
      expect(shown(container), ['sent-request-0000000001']);
      hold.complete();
      await slow;
      expect(shown(container), ['sent-request-0000000001']);
    });

    test('an older page is dropped after a refresh, leaving no gap', () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m3', '3')], 'c3'),
          'c3': ([chatText('m1', '1'), chatText('m2', '2')], null),
          'c5': ([chatText('m4', '4')], 'c4'),
          'c4': ([chatText('m3', '3')], 'c3'),
        };
      final (container, chat) = await start(server);
      final hold = server.holdNextHistory = Completer<void>();
      final older = chat.loadOlder();
      await Future<void>.delayed(Duration.zero);
      server.pages[null] = ([chatText('m5', '5')], 'c5');
      await chat.refresh();
      // A second "older" request is under way when the first one answers.
      final next = chat.loadOlder();
      hold.complete();
      await older;
      await next;
      expect(shown(container), ['m4', 'm5']);
      await chat.loadOlder();
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2', 'm3', 'm4', 'm5']);
    });

    test(
      'refresh keeps loaded history while replacing withdrawn records',
      () async {
        final server = FakeSupportChatServer()
          ..pages = {
            null: ([chatText('latest', 'Latest')], 'older'),
            'older': ([chatText('first', 'First'), chatPhoto('photo-1')], null),
          };
        final (container, chat) = await start(server);
        await chat.loadOlder();
        expect(shown(container), ['first', 'message-of-photo-1', 'latest']);

        server.pages['older'] = ([chatText('first', 'First')], null);
        await chat.refresh();
        expect(shown(container), ['first', 'latest']);
      },
    );

    test('a message already shown is never added twice', () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m2', '2'), chatText('m3', '3')], 'c2'),
          'c2': ([chatText('m1', '1'), chatText('m2', '2')], null),
        };
      final (container, chat) = await start(server);
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2', 'm3']);
    });

    test('a failed older page can be asked for again', () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m2', '2')], 'c2'),
          'c2': ([chatText('m1', '1')], null),
        };
      final (container, chat) = await start(server);
      server.historyStatus = 500;
      await chat.loadOlder();
      final failed = container
          .read(supportChatControllerProvider(target))
          .requireValue;
      expect(failed.olderError, isNotNull);
      expect(failed.loadingOlder, isFalse);
      server.historyStatus = 200;
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2']);
    });
  });
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeSupportChatServer server, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  SupportChatAttachmentPicker? attachmentPicker,
  _VoiceRecorder? voiceRecorder,
  bool dashboardEntry = false,
}) async {
  GoRoute page(String path, String Function(GoRouterState) label) => GoRoute(
    path: path,
    builder: (_, state) => Scaffold(appBar: AppBar(), body: Text(label(state))),
  );
  final router = GoRouter(
    initialLocation: AppRoutes.clientSupportChat,
    routes: [
      GoRoute(
        path: AppRoutes.clientSupportChat,
        builder: (_, _) => dashboardEntry
            ? const ClientStaffSupportPage(clientId: 'asha')
            : const ClientSupportChatPage(clientId: 'asha'),
      ),
      page(AppRoutes.clientPrivacyPreferences, (_) => 'privacy page'),
      page(AppRoutes.clientMeals, (_) => 'meals page'),
      page(
        '${AppRoutes.clientMealPhotos}/:photoId',
        (state) => 'photo ${state.pathParameters['photoId']}',
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supportChatRepositoryProvider.overrideWithValue(server.repository),
        if (voiceRecorder != null)
          supportChatVoiceRecorderProvider.overrideWithValue(
            () => voiceRecorder,
          ),
        if (attachmentPicker != null)
          supportChatAttachmentPickerProvider.overrideWithValue(
            attachmentPicker,
          ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(ClientSupportChatPage)),
  );
}
