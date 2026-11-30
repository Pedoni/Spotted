import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spotted/core/error/failure.dart';
import 'package:spotted/core/widgets/inline_progress.dart';

import '../../helpers/fake_auth_repository.dart';
import '../../helpers/fake_repositories.dart';
import '../../helpers/pump_app.dart';

void main() {
  late FakeAuthRepository auth;

  Future<void> openPage(
    WidgetTester tester, {
    FakeChannelsRepository? channels,
  }) async {
    auth = FakeAuthRepository(user: loggedInUser);
    await pumpApp(
      tester,
      auth: auth,
      channels: channels,
      screenSize: tallScreen,
    );
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elimina profilo'));
    await tester.pumpAndSettle();
  }

  Finder passwordField() =>
      find.widgetWithText(TextFormField, 'Password attuale');

  final submitButton = find.widgetWithText(
    FilledButton,
    'Elimina il mio profilo',
  );

  Finder confirm() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Elimina per sempre'),
  );

  testWidgets('la voce del Profilo è attiva e apre la pagina', (tester) async {
    await openPage(tester);

    expect(
      find.textContaining('è definitivo e non si può annullare'),
      findsOneWidget,
    );
    expect(find.text('i tuoi commenti'), findsOneWidget);
    expect(find.textContaining('i tuoi spot, con i commenti'), findsOneWidget);
    expect(find.textContaining('le tue chat'), findsOneWidget);
    expect(
      find.textContaining('il tuo profilo e il tuo username'),
      findsOneWidget,
    );
    expect(passwordField(), findsOneWidget);
    expect(submitButton, findsOneWidget);
  });

  testWidgets('senza password non parte', (tester) async {
    await openPage(tester);

    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(find.text('Scrivi la password attuale'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(auth.deleteCalls, isEmpty);
  });

  testWidgets('chiede conferma; annullando non succede niente', (
    tester,
  ) async {
    await openPage(tester);

    await tester.enterText(passwordField(), 'vecchiapassword');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    expect(find.text('Eliminare il profilo?'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();

    expect(auth.deleteCalls, isEmpty);
    expect(find.text('Elimina il mio profilo'), findsOneWidget);
  });

  testWidgets('confermando elimina e porta all accesso', (tester) async {
    await openPage(tester);

    await tester.enterText(passwordField(), 'vecchiapassword');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(confirm());
    await tester.pumpAndSettle();

    expect(auth.deleteCalls.single, 'vecchiapassword');
    expect(auth.user, isNull);
    // Il router porta alla pagina di accesso.
    expect(find.text('Accedi'), findsWidgets);
    expect(find.text('Elimina il mio profilo'), findsNothing);
  });

  testWidgets('password sbagliata: lo dice e non esce', (tester) async {
    await openPage(tester);

    await tester.enterText(passwordField(), 'sbagliata123');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(confirm());
    await tester.pumpAndSettle();

    expect(find.text('La password attuale non è corretta'), findsOneWidget);
    expect(auth.user, isNotNull);
    expect(find.text('Elimina il mio profilo'), findsOneWidget);
  });

  testWidgets('errore di rete: messaggio e si può riprovare', (tester) async {
    await openPage(tester);
    auth.deleteError = const NetworkFailure();

    await tester.enterText(passwordField(), 'vecchiapassword');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(confirm());
    await tester.pumpAndSettle();

    expect(find.text('Problema di connessione. Riprova.'), findsOneWidget);
    expect(auth.user, isNotNull);

    auth.deleteError = null;
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(confirm());
    await tester.pumpAndSettle();

    expect(auth.user, isNull);
  });

  testWidgets('mentre elimina il pulsante è fermo', (tester) async {
    await openPage(tester);
    final gate = Completer<void>();
    auth.changeGate = gate;

    await tester.enterText(passwordField(), 'vecchiapassword');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(confirm());
    await tester.pump();

    expect(find.byType(InlineProgress), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );

    gate.complete();
    await tester.pumpAndSettle();
    expect(auth.user, isNull);
  });

  group('chi ha dei canali', () {
    final mine = [
      makeChannel(1, name: 'Spotted Pisa'),
      makeChannel(2, name: 'Spotted Lucca'),
    ];

    testWidgets('non può eliminare: vede i canali da eliminare prima', (
      tester,
    ) async {
      await openPage(
        tester,
        channels: FakeChannelsRepository(channels: mine, mine: mine),
      );

      expect(find.textContaining('Hai dei canali'), findsOneWidget);
      expect(find.text('Spotted Pisa'), findsOneWidget);
      expect(find.text('Spotted Lucca'), findsOneWidget);
      // Né la password né il pulsante: non si può procedere.
      expect(passwordField(), findsNothing);
      expect(submitButton, findsNothing);
    });

    testWidgets('toccando un canale lo si apre', (tester) async {
      await openPage(
        tester,
        channels: FakeChannelsRepository(channels: mine, mine: mine),
      );

      await tester.tap(find.text('Spotted Lucca'));
      await tester.pumpAndSettle();

      expect(find.text('Pubblica uno spot'), findsOneWidget);
    });

    testWidgets('se il database dice che ha canali, la pagina si aggiorna', (
      tester,
    ) async {
      final repo = FakeChannelsRepository(channels: mine);
      await openPage(tester, channels: repo);
      // I canali compaiono dopo aver aperto la pagina (per esempio creati da
      // un altro telefono): il database risponde "ha canali".
      repo.mine = mine;
      auth.deleteError = const OwnsChannelsFailure();

      await tester.enterText(passwordField(), 'vecchiapassword');
      await tester.tap(submitButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm());
      await tester.pumpAndSettle();

      expect(find.textContaining('Hai dei canali'), findsWidgets);
      expect(passwordField(), findsNothing);
      expect(auth.user, isNotNull);
    });

    testWidgets('dopo aver eliminato i canali si può procedere', (
      tester,
    ) async {
      final repo = FakeChannelsRepository(channels: mine, mine: [...mine]);
      await openPage(tester, channels: repo);
      expect(passwordField(), findsNothing);

      // Eliminati i canali, riaprendo la pagina si può eliminare.
      repo.mine = [];
      await tester.tap(find.byTooltip('Indietro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Elimina profilo'));
      await tester.pumpAndSettle();

      expect(passwordField(), findsOneWidget);
    });
  });
}
