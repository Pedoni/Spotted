import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spotted/core/error/failure.dart';
import 'package:spotted/features/chat/domain/entities/chat_message_kind.dart';
import 'package:spotted/features/reports/domain/entities/report_reason.dart';

import '../../../helpers/fake_repositories.dart';
import '../../../helpers/pump_app.dart';

void main() {
  late FakeChatRepository chat;
  late FakeReportsRepository reports;

  Future<void> openChat(
    WidgetTester tester,
    FakeChatRepository repository,
  ) async {
    chat = repository;
    reports = FakeReportsRepository();
    await pumpApp(tester, chat: repository, reports: reports);
    await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
  }

  FakeChatRepository personChat({bool closed = false, bool author = true}) {
    return FakeChatRepository(
      chats: [makeChat(1, iAmAuthor: author, closed: closed)],
      messages: {
        'ch1': [
          makeMessage(1, content: 'Un insulto'),
          makeMessage(2, content: 'Ciao a te', isMine: true),
        ],
      },
    );
  }

  final leaveMenu = find.byTooltip('Altre azioni');

  Future<void> tapLeave(WidgetTester tester) async {
    await tester.tap(leaveMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Esci dalla chat'));
    await tester.pumpAndSettle();
  }

  Finder confirmLeave() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Esci'),
  );

  group('segnalare un messaggio', () {
    testWidgets('tenendo premuto il messaggio dell altro si segnala', (
      tester,
    ) async {
      await openChat(tester, personChat());

      await tester.longPress(find.text('Un insulto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Segnala messaggio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Offensivo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();

      expect(reports.messageCalls.single, (
        messageId: 'm1',
        reason: ReportReason.offensive,
        details: null,
      ));
      expect(find.text('Segnalazione inviata'), findsOneWidget);
    });

    testWidgets('i propri messaggi non si segnalano', (tester) async {
      await openChat(tester, personChat());

      await tester.longPress(find.text('Ciao a te'));
      await tester.pumpAndSettle();

      expect(find.text('Segnala messaggio'), findsNothing);
    });

    testWidgets('chiudendo il foglio non parte niente', (tester) async {
      await openChat(tester, personChat());

      await tester.longPress(find.text('Un insulto'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.text('Segnala messaggio'), findsNothing);
      expect(reports.messageCalls, isEmpty);
    });

    testWidgets('già segnalato: messaggio dedicato', (tester) async {
      await openChat(tester, personChat());
      reports.reportError = const ConflictFailure();

      await tester.longPress(find.text('Un insulto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Segnala messaggio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spam'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();

      expect(find.text('Hai già segnalato questo contenuto'), findsOneWidget);
    });

    testWidgets('i messaggi di sistema non si segnalano', (tester) async {
      await openChat(
        tester,
        FakeChatRepository(
          chats: [makeChannelChat(1)],
          messages: {
            'cc1': [
              makeMessage(
                1,
                content: 'Ombrello perso',
                kind: ChatMessageKind.spotSent,
                spotId: 's1',
              ),
            ],
          },
        ),
      );

      await tester.longPress(find.text('Ombrello perso'));
      await tester.pumpAndSettle();

      expect(find.text('Segnala messaggio'), findsNothing);
    });
  });

  group('uscire dalla chat', () {
    testWidgets('chiede conferma; annullando la chat resta', (tester) async {
      await openChat(tester, personChat());

      await tapLeave(tester);
      expect(find.text('Uscire dalla chat?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      expect(chat.leaveCalls, isEmpty);
      expect(find.text('Ciao a te'), findsOneWidget);
    });

    testWidgets('esce: torna all elenco e la chat non c è più', (tester) async {
      await openChat(tester, personChat());

      await tapLeave(tester);
      expect(
        find.textContaining("l'altra persona non potrà più scriverti"),
        findsOneWidget,
      );
      await tester.tap(confirmLeave());
      await tester.pumpAndSettle();

      expect(chat.leaveCalls.single, 'ch1');
      expect(find.text('Hai lasciato la chat'), findsOneWidget);
      expect(find.text('Ancora nessuna chat'), findsOneWidget);
    });

    testWidgets('il commentatore può uscire come l autore', (tester) async {
      await openChat(tester, personChat(author: false));

      await tapLeave(tester);
      await tester.tap(confirmLeave());
      await tester.pumpAndSettle();

      expect(chat.leaveCalls.single, 'ch1');
    });

    testWidgets('errore: resta nella chat e lo dice', (tester) async {
      await openChat(tester, personChat());
      chat.leaveError = const NetworkFailure();

      await tapLeave(tester);
      await tester.tap(confirmLeave());
      await tester.pumpAndSettle();

      expect(find.text('Problema di connessione. Riprova.'), findsOneWidget);
      expect(find.text('Ciao a te'), findsOneWidget);
    });

    testWidgets('nella chat con un canale il testo dice che sparisce', (
      tester,
    ) async {
      await openChat(
        tester,
        FakeChatRepository(chats: [makeChannelChat(1)]),
      );

      await tapLeave(tester);

      expect(
        find.textContaining('spariscono per tutti e due'),
        findsOneWidget,
      );
      await tester.tap(confirmLeave());
      await tester.pumpAndSettle();
      expect(chat.leaveCalls.single, 'cc1');
    });

    testWidgets('il proprietario di un canale non ha "Esci" (ha il blocco)', (
      tester,
    ) async {
      await openChat(
        tester,
        FakeChatRepository(chats: [makeChannelChat(1, owner: true)]),
      );

      await tester.tap(find.byTooltip('Strumenti del proprietario'));
      await tester.pumpAndSettle();

      expect(find.text('Esci dalla chat'), findsNothing);
    });
  });

  group('chat chiusa dall altra persona', () {
    testWidgets('si leggono i messaggi ma non si scrive', (tester) async {
      await openChat(tester, personChat(closed: true));

      expect(find.text('Un insulto'), findsOneWidget);
      expect(
        find.text(
          "L'altra persona ha lasciato la chat: non si può più scrivere.",
        ),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('si può ancora uscire e segnalare', (tester) async {
      await openChat(tester, personChat(closed: true));

      expect(leaveMenu, findsOneWidget);
      await tester.longPress(find.text('Un insulto'));
      await tester.pumpAndSettle();
      expect(find.text('Segnala messaggio'), findsOneWidget);
    });

    testWidgets('chat aperta: il campo per scrivere c è', (tester) async {
      await openChat(tester, personChat());

      expect(find.byType(TextField), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
    });
  });
}
