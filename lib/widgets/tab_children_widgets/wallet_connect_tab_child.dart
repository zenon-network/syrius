import 'package:flutter/material.dart';
import 'package:layout/layout.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Tab content displaying WalletConnect QR, URI, camera, pairing, and session
/// cards.
class WalletConnectTabChild extends StatelessWidget {
  /// Creates a [WalletConnectTabChild].
  const WalletConnectTabChild({super.key});

  @override
  Widget build(BuildContext context) {
    final PlatformCapabilities caps = platformCapabilities;
    return Column(
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: WalletConnectFallbackBanner(),
        ),
        Expanded(
          child: StandardFluidLayout(
            children: <FluidCell>[
              if (caps.supportsScreenCapture)
                FluidCell(
                  width: context.layout.value(
                    xl: kStaggeredNumOfColumns ~/ 3,
                    lg: kStaggeredNumOfColumns ~/ 3,
                    md: kStaggeredNumOfColumns ~/ 3,
                    sm: kStaggeredNumOfColumns ~/ 3,
                    xs: kStaggeredNumOfColumns ~/ 2,
                  ),
                  child: const WalletConnectQrCard(),
                ),
              FluidCell(
                width: context.layout.value(
                  xl: kStaggeredNumOfColumns ~/ 3,
                  lg: kStaggeredNumOfColumns ~/ 3,
                  md: kStaggeredNumOfColumns ~/ 3,
                  sm: kStaggeredNumOfColumns ~/ 3,
                  xs: kStaggeredNumOfColumns ~/ 2,
                ),
                child: const WalletConnectUriCard(),
              ),
              FluidCell(
                width: context.layout.value(
                  xl: kStaggeredNumOfColumns ~/ 3,
                  lg: kStaggeredNumOfColumns ~/ 3,
                  md: kStaggeredNumOfColumns ~/ 3,
                  sm: kStaggeredNumOfColumns ~/ 3,
                  xs: kStaggeredNumOfColumns ~/ 2,
                ),
                child: const WalletConnectCameraCard(),
              ),
              FluidCell(
                width: context.layout.value(
                  xl: kStaggeredNumOfColumns ~/ 2,
                  xs: kStaggeredNumOfColumns,
                ),
                height: kStaggeredNumOfColumns / 4,
                child: const WalletConnectPairingsCard(),
              ),
              FluidCell(
                width: context.layout.value(
                  xl: kStaggeredNumOfColumns ~/ 2,
                  xs: kStaggeredNumOfColumns,
                ),
                height: kStaggeredNumOfColumns / 4,
                child: const WalletConnectSessionsCard(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
