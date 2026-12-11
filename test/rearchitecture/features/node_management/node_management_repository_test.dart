import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_node_management_screen.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/node_management.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

void main() {
  group('DefaultNodeManagementRepository verified public nodes', () {
    late List<String> previousDefaultNodes;
    late List<String> previousCommunityNodes;
    late List<String> previousDbNodes;
    late String? previousCurrentNode;
    late SharedPrefsService? previousSharedPrefs;
    late PlatformCapabilities? previousCapabilities;

    setUp(() async {
      previousDefaultNodes = List<String>.of(kDefaultNodes);
      previousCommunityNodes = List<String>.of(kDefaultCommunityNodes);
      previousDbNodes = List<String>.of(kDbNodes);
      previousCurrentNode = kCurrentNode;
      previousSharedPrefs = sharedPrefsService;
      previousCapabilities = sl.isRegistered<PlatformCapabilities>()
          ? sl<PlatformCapabilities>()
          : null;
      if (previousCapabilities != null) {
        await sl.unregister<PlatformCapabilities>();
      }
    });

    tearDown(() async {
      kDefaultNodes = previousDefaultNodes;
      kDefaultCommunityNodes = previousCommunityNodes;
      kDbNodes = previousDbNodes;
      kCurrentNode = previousCurrentNode;
      sharedPrefsService = previousSharedPrefs;
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      if (previousCapabilities != null) {
        sl.registerSingleton<PlatformCapabilities>(previousCapabilities!);
      }
    });

    test('mobile exposes all 3 verified public wss:// nodes as community nodes '
        'even when kDefaultCommunityNodes starts empty', () {
      kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
      kDefaultCommunityNodes = <String>[];
      kDbNodes = <String>[];
      kCurrentNode = null;

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.ios(),
          );

      final List<String> available = repository.getAvailableNodes();
      expect(available, kDefaultPublicCommunityNodes);
      expect(available.toSet().length, 3);
      expect(available, isNot(contains(kEmbeddedNode)));
      expect(available, isNot(contains(kLocalhostDefaultNodeUrl)));

      for (final String node in kDefaultPublicCommunityNodes) {
        expect(node, startsWith('wss://'));
        expect(InputValidators.node(node), isNull);
        expect(repository.isCommunityNode(node), isTrue);
        expect(repository.isDefaultNode(node), isFalse);
      }

      expect(
        repository.getCurrentNode(fallback: kEmbeddedNode),
        isIn(kDefaultPublicCommunityNodes),
      );

      repository.shuffleCommunityNodes();
      expect(
        kDefaultCommunityNodes,
        unorderedEquals(kDefaultPublicCommunityNodes),
      );
    });

    test(
      'deduplicates overlapping CI community nodes and custom DB nodes cleanly',
      () {
        kDefaultNodes = <String>[];
        kDefaultCommunityNodes = <String>[
          'wss://ci-extra.zenon.example:35998',
          'wss://node.zenonhub.io:35998',
        ];
        kDbNodes = <String>[
          'wss://my.hc1node.com:35998',
          'wss://custom.zenon.example:35998',
          kEmbeddedNode,
        ];

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              capabilities: const RuntimePlatformCapabilities.android(),
            );

        final List<String> available = repository.getAvailableNodes();
        expect(available, <String>[
          'wss://ci-extra.zenon.example:35998',
          'wss://node.zenonhub.io:35998',
          'wss://my.hc1node.com:35998',
          'wss://node.atsocy.com:35998',
          'wss://custom.zenon.example:35998',
        ]);
        expect(available.toSet().length, available.length);
        expect(
          repository.isCommunityNode('wss://my.hc1node.com:35998'),
          isTrue,
        );
        expect(
          repository.isCommunityNode('wss://custom.zenon.example:35998'),
          isFalse,
        );
      },
    );

    test(
      'desktop includes all 3 verified public wss:// nodes alongside Embedded '
      'Node while preserving kEmbeddedNode as default',
      () {
        kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
        kDefaultCommunityNodes = <String>[];
        kDbNodes = <String>[];
        kCurrentNode = null;

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              capabilities: const RuntimePlatformCapabilities.macOS(),
            );

        final List<String> available = repository.getAvailableNodes();
        expect(available, <String>[
          kEmbeddedNode,
          kLocalhostDefaultNodeUrl,
          ...kDefaultPublicCommunityNodes,
        ]);
        expect(available.toSet().length, 5);
        expect(repository.isDefaultNode(kEmbeddedNode), isTrue);
        expect(repository.isCommunityNode(kEmbeddedNode), isFalse);
        for (final String node in kDefaultPublicCommunityNodes) {
          expect(repository.isCommunityNode(node), isTrue);
          expect(repository.isDefaultNode(node), isFalse);
        }
        expect(
          repository.getCurrentNode(fallback: kEmbeddedNode),
          kEmbeddedNode,
        );
      },
    );

    testWidgets(
      'MobileNodeManagementScreen renders all 3 verified public wss:// nodes '
      'as selectable community nodes without Embedded Node',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const PlatformCapabilities iosCaps = RuntimePlatformCapabilities.ios();
        sl.registerSingleton<PlatformCapabilities>(iosCaps);
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
        kDefaultCommunityNodes = <String>[];
        kDbNodes = <String>[];
        kCurrentNode = kDefaultPublicCommunityNodes.first;

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              prefsService: prefs,
              capabilities: iosCaps,
            );
        final NodeManagementBloc bloc = NodeManagementBloc(
          checkChainIdMismatch: true,
          resetHtlcBlockHeightOnChange: false,
          repository: repository,
          shuffleCommunityNodes: false,
        );
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(bloc: bloc),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text(kEmbeddedNode), findsNothing);
        for (final String node in kDefaultPublicCommunityNodes) {
          expect(find.text(node), findsWidgets);
        }
        expect(find.text('Community Node'), findsNWidgets(3));
        expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
      },
    );

    testWidgets(
      'desktop NodeManagementScreen defaults to Embedded Node and lists all 3 '
      'verified public wss:// nodes alongside it',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const PlatformCapabilities macCaps =
            RuntimePlatformCapabilities.macOS();
        sl.registerSingleton<PlatformCapabilities>(macCaps);
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
        kDefaultCommunityNodes = <String>[];
        kDbNodes = <String>[];
        kCurrentNode = null;

        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
        when(
          () => notificationsBloc.state,
        ).thenReturn(const NotificationsState());
        when(
          () => notificationsBloc.stream,
        ).thenAnswer((_) => const Stream<NotificationsState>.empty());

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              prefsService: prefs,
              capabilities: macCaps,
            );
        final NodeManagementBloc bloc = NodeManagementBloc(
          checkChainIdMismatch: false,
          resetHtlcBlockHeightOnChange: false,
          repository: repository,
          shuffleCommunityNodes: false,
        );
        addTearDown(bloc.close);

        expect(bloc.state.selectedNode, kEmbeddedNode);
        expect(bloc.state.confirmedNode, kEmbeddedNode);

        await tester.pumpWidget(
          BlocProvider<NotificationsBloc>.value(
            value: notificationsBloc,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: NodeManagementScreen(bloc: bloc),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        expect(find.text('Embedded node'), findsOneWidget);
        for (final String node in kDefaultPublicCommunityNodes) {
          expect(find.text(node), findsOneWidget);
        }
      },
    );

    test('rejects remote plaintext ws:// with LocalizedSyriusException and '
        'filters stale ws:// entries from available/current nodes', () async {
      kDefaultNodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
      kDefaultCommunityNodes = <String>[];
      kDbNodes = <String>[
        'ws://1.2.3.4:35998',
        'wss://valid.zenon.example:35998',
      ];
      kCurrentNode = 'ws://1.2.3.4:35998';

      final DefaultNodeManagementRepository desktopRepo =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.macOS(),
          );

      expect(
        desktopRepo.getAvailableNodes(),
        isNot(contains('ws://1.2.3.4:35998')),
      );
      expect(
        desktopRepo.getAvailableNodes(),
        contains('wss://valid.zenon.example:35998'),
      );
      expect(
        desktopRepo.getCurrentNode(fallback: kEmbeddedNode),
        kEmbeddedNode,
      );

      final Matcher throwsRemoteWssError = throwsA(
        isA<LocalizedSyriusException>().having(
          (LocalizedSyriusException e) => e.code,
          'code',
          SyriusErrorCode.remoteNodeRequiresWss,
        ),
      );

      await expectLater(
        () => desktopRepo.connectToNode('ws://1.2.3.4:35998'),
        throwsRemoteWssError,
      );
      await expectLater(
        () => desktopRepo.addCustomNode('ws://1.2.3.4:35998'),
        throwsRemoteWssError,
      );
      await expectLater(
        () => desktopRepo.updateCustomNode(
          oldNode: 'wss://valid.zenon.example:35998',
          newNode: 'ws://1.2.3.4:35998',
        ),
        throwsRemoteWssError,
      );

      final DefaultNodeManagementRepository mobileRepo =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.ios(),
          );
      await expectLater(
        () => mobileRepo.connectToNode(kLocalhostDefaultNodeUrl),
        throwsRemoteWssError,
      );
      await expectLater(
        () => mobileRepo.addCustomNode(kLocalhostDefaultNodeUrl),
        throwsRemoteWssError,
      );
    });
  });
}
