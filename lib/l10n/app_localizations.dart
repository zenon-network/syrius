import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @aboutToReceiveFundsBackUp.
  ///
  /// In en, this message translates to:
  /// **'About to receive funds? Back up your recovery phrase so you never lose access.'**
  String get aboutToReceiveFundsBackUp;

  /// No description provided for @abstain.
  ///
  /// In en, this message translates to:
  /// **'Abstain'**
  String get abstain;

  /// No description provided for @accelerator.
  ///
  /// In en, this message translates to:
  /// **'Accelerator'**
  String get accelerator;

  /// No description provided for @acceleratorAvailableBalance.
  ///
  /// In en, this message translates to:
  /// **'Accelerator available balance'**
  String get acceleratorAvailableBalance;

  /// No description provided for @acceleratorDonations.
  ///
  /// In en, this message translates to:
  /// **'Accelerator Donations'**
  String get acceleratorDonations;

  /// No description provided for @acceleratorFundEmpty.
  ///
  /// In en, this message translates to:
  /// **'Accelerator fund empty'**
  String get acceleratorFundEmpty;

  /// No description provided for @acceleratorStats.
  ///
  /// In en, this message translates to:
  /// **'Accelerator Stats'**
  String get acceleratorStats;

  /// No description provided for @accepted.
  ///
  /// In en, this message translates to:
  /// **'Accepted'**
  String get accepted;

  /// No description provided for @accessWallet.
  ///
  /// In en, this message translates to:
  /// **'Access wallet'**
  String get accessWallet;

  /// No description provided for @accountChainHeight.
  ///
  /// In en, this message translates to:
  /// **'Account-chain height'**
  String get accountChainHeight;

  /// No description provided for @accountChainOf.
  ///
  /// In en, this message translates to:
  /// **'Account chain of {label}'**
  String accountChainOf(String label);

  /// No description provided for @accountChainStats.
  ///
  /// In en, this message translates to:
  /// **'Account-chain Stats'**
  String get accountChainStats;

  /// No description provided for @acknowledged.
  ///
  /// In en, this message translates to:
  /// **'Acknowledged'**
  String get acknowledged;

  /// No description provided for @actionCannotBeUndoneConfirmOnceMore.
  ///
  /// In en, this message translates to:
  /// **'This action cannot be undone. Confirm once more to proceed.'**
  String get actionCannotBeUndoneConfirmOnceMore;

  /// No description provided for @actionsLabel.
  ///
  /// In en, this message translates to:
  /// **'Actions'**
  String get actionsLabel;

  /// No description provided for @activate.
  ///
  /// In en, this message translates to:
  /// **'Activate'**
  String get activate;

  /// No description provided for @activateSpork.
  ///
  /// In en, this message translates to:
  /// **'Activate spork'**
  String get activateSpork;

  /// No description provided for @activatedAtHeight.
  ///
  /// In en, this message translates to:
  /// **'Activated #{height}'**
  String activatedAtHeight(String height);

  /// No description provided for @active.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get active;

  /// No description provided for @activeChainChangedBeforeWipe.
  ///
  /// In en, this message translates to:
  /// **'Active chain changed from Chain {expectedChainId} to Chain {actualChainId} before wipe started. Please confirm again.'**
  String activeChainChangedBeforeWipe(int expectedChainId, int actualChainId);

  /// No description provided for @activePillars.
  ///
  /// In en, this message translates to:
  /// **'Active Pillars'**
  String get activePillars;

  /// No description provided for @activeSentinels.
  ///
  /// In en, this message translates to:
  /// **'Active Sentinels'**
  String get activeSentinels;

  /// No description provided for @activeSwap.
  ///
  /// In en, this message translates to:
  /// **'Active swap'**
  String get activeSwap;

  /// No description provided for @activity.
  ///
  /// In en, this message translates to:
  /// **'Activity'**
  String get activity;

  /// No description provided for @addAWallet.
  ///
  /// In en, this message translates to:
  /// **'Add a wallet'**
  String get addAWallet;

  /// No description provided for @addAddress.
  ///
  /// In en, this message translates to:
  /// **'Add address'**
  String get addAddress;

  /// Action label for adding one or more wallet addresses.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Add 1 address} other{Add {count} addresses}}'**
  String addAddressesCount(int count);

  /// No description provided for @addContact.
  ///
  /// In en, this message translates to:
  /// **'Add contact'**
  String get addContact;

  /// No description provided for @addNode.
  ///
  /// In en, this message translates to:
  /// **'Add node'**
  String get addNode;

  /// No description provided for @addressCopied.
  ///
  /// In en, this message translates to:
  /// **'Address copied'**
  String get addressCopied;

  /// No description provided for @addWallet.
  ///
  /// In en, this message translates to:
  /// **'Add a wallet'**
  String get addWallet;

  /// No description provided for @address.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get address;

  /// No description provided for @addressAlreadyInContacts.
  ///
  /// In en, this message translates to:
  /// **'Address is already saved in contacts'**
  String get addressAlreadyInContacts;

  /// No description provided for @addressLabel.
  ///
  /// In en, this message translates to:
  /// **'Address label'**
  String get addressLabel;

  /// No description provided for @addressNotInWalletList.
  ///
  /// In en, this message translates to:
  /// **'Address {address} is not present in the wallet address list.'**
  String addressNotInWalletList(String address);

  /// No description provided for @addressNumber.
  ///
  /// In en, this message translates to:
  /// **'Address {index}'**
  String addressNumber(int index);

  /// No description provided for @addressOwnsOrProducesNoPillar.
  ///
  /// In en, this message translates to:
  /// **'This address owns or produces no pillar'**
  String get addressOwnsOrProducesNoPillar;

  /// No description provided for @addressSearchDescription.
  ///
  /// In en, this message translates to:
  /// **'Addresses can be searched by label - \"Address 1\" - and by hex value - \"z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0\"'**
  String get addressSearchDescription;

  /// No description provided for @addressToCollectRewards.
  ///
  /// In en, this message translates to:
  /// **'The address that will be able to collect the Pillar rewards'**
  String get addressToCollectRewards;

  /// No description provided for @addressToProduceMomentums.
  ///
  /// In en, this message translates to:
  /// **'The address that will produce momentums, get it from znn-controller'**
  String get addressToProduceMomentums;

  /// No description provided for @addresses.
  ///
  /// In en, this message translates to:
  /// **'Addresses'**
  String get addresses;

  /// No description provided for @advancedTwentyFourWordPhrase.
  ///
  /// In en, this message translates to:
  /// **'Advanced: 24-word phrase'**
  String get advancedTwentyFourWordPhrase;

  /// No description provided for @all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @allAddresses.
  ///
  /// In en, this message translates to:
  /// **'All addresses'**
  String get allAddresses;

  /// No description provided for @allDonatedFundsGoToAccelerator.
  ///
  /// In en, this message translates to:
  /// **'All donated funds go directly into the Accelerator address'**
  String get allDonatedFundsGoToAccelerator;

  /// No description provided for @allWalletDataErasedPermanently.
  ///
  /// In en, this message translates to:
  /// **'All your wallet data will be erased permanently. Make sure you have a backup of your mnemonic or Seed Vault & Seed Vault Key before you proceed with erasing the wallet'**
  String get allWalletDataErasedPermanently;

  /// No description provided for @alphanetChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Alphanet chain identifier'**
  String get alphanetChainIdentifier;

  /// No description provided for @alreadyVoted.
  ///
  /// In en, this message translates to:
  /// **'Already voted'**
  String get alreadyVoted;

  /// No description provided for @alsoTheEyeOnHome.
  ///
  /// In en, this message translates to:
  /// **'Also the eye on Home'**
  String get alsoTheEyeOnHome;

  /// No description provided for @amount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get amount;

  /// No description provided for @anotherAddress.
  ///
  /// In en, this message translates to:
  /// **'Another address'**
  String get anotherAddress;

  /// No description provided for @anyFileNameAcceptedAsSyriusKeyfile.
  ///
  /// In en, this message translates to:
  /// **'Any file name. It is accepted if it decrypts as a Syrius keyfile.'**
  String get anyFileNameAcceptedAsSyriusKeyfile;

  /// No description provided for @anyoneWithRecoveryPhraseControlsFunds.
  ///
  /// In en, this message translates to:
  /// **'Anyone with your recovery phrase can access your funds.'**
  String get anyoneWithRecoveryPhraseControlsFunds;

  /// No description provided for @approve.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get approve;

  /// No description provided for @approveAndContinue.
  ///
  /// In en, this message translates to:
  /// **'Approve & continue'**
  String get approveAndContinue;

  /// No description provided for @approveConfigUpdates.
  ///
  /// In en, this message translates to:
  /// **'Approve config updates'**
  String get approveConfigUpdates;

  /// No description provided for @appWillCloseAfterEmbeddedNodeStops.
  ///
  /// In en, this message translates to:
  /// **'The app will close after the Embedded Node has been stopped'**
  String get appWillCloseAfterEmbeddedNodeStops;

  /// No description provided for @apps.
  ///
  /// In en, this message translates to:
  /// **'Apps'**
  String get apps;

  /// No description provided for @aprEst.
  ///
  /// In en, this message translates to:
  /// **'APR est.'**
  String get aprEst;

  /// No description provided for @areYouSureTranfer.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to transfer {amount} {symbol} to {recipient} ?'**
  String areYouSureTranfer(Object amount, Object recipient, Object symbol);

  /// No description provided for @article.
  ///
  /// In en, this message translates to:
  /// **'Article'**
  String get article;

  /// No description provided for @asset.
  ///
  /// In en, this message translates to:
  /// **'Asset'**
  String get asset;

  /// Displays the number of unlock attempts remaining before wallet reset.
  ///
  /// In en, this message translates to:
  /// **'{count} attempts left'**
  String attemptsLeft(int count);

  /// No description provided for @authenticateToBackUpWallet.
  ///
  /// In en, this message translates to:
  /// **'Authenticate to back up your wallet'**
  String get authenticateToBackUpWallet;

  /// No description provided for @authenticateToViewRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Authenticate to view your recovery phrase'**
  String get authenticateToViewRecoveryPhrase;

  /// No description provided for @auto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get auto;

  /// No description provided for @autoDetected.
  ///
  /// In en, this message translates to:
  /// **'Auto-detected'**
  String get autoDetected;

  /// No description provided for @autoEraseLimitChanged.
  ///
  /// In en, this message translates to:
  /// **'Auto-erase attempts limit successfully changed'**
  String get autoEraseLimitChanged;

  /// No description provided for @autoEraseLimitNowAttempts.
  ///
  /// In en, this message translates to:
  /// **'The auto-erase limit has now {attempts} attempt(s)'**
  String autoEraseLimitNowAttempts(String attempts);

  /// No description provided for @autoEraseWallet.
  ///
  /// In en, this message translates to:
  /// **'Auto-erase wallet'**
  String get autoEraseWallet;

  /// No description provided for @autoLockWallet.
  ///
  /// In en, this message translates to:
  /// **'Auto-lock wallet'**
  String get autoLockWallet;

  /// No description provided for @autoReceive.
  ///
  /// In en, this message translates to:
  /// **'Auto-receive'**
  String get autoReceive;

  /// No description provided for @autoReceiveOff.
  ///
  /// In en, this message translates to:
  /// **'Auto-receive off'**
  String get autoReceiveOff;

  /// No description provided for @autoReceiveOn.
  ///
  /// In en, this message translates to:
  /// **'Auto-receive on'**
  String get autoReceiveOn;

  /// No description provided for @autoReceiver.
  ///
  /// In en, this message translates to:
  /// **'Auto-receiver'**
  String get autoReceiver;

  /// No description provided for @autoReceiverPreferenceStatus.
  ///
  /// In en, this message translates to:
  /// **'Auto-receiver preference was {status}'**
  String autoReceiverPreferenceStatus(String status);

  /// No description provided for @autoReceiverStatus.
  ///
  /// In en, this message translates to:
  /// **'Auto-receiver {status}'**
  String autoReceiverStatus(String status);

  /// No description provided for @autoShownWhenSelectedAddressOwnsOne.
  ///
  /// In en, this message translates to:
  /// **'Auto: shown when the selected address owns one'**
  String get autoShownWhenSelectedAddressOwnsOne;

  /// No description provided for @automaticUpdateChecks.
  ///
  /// In en, this message translates to:
  /// **'Automatic update checks'**
  String get automaticUpdateChecks;

  /// No description provided for @automaticallyReceiveTransactions.
  ///
  /// In en, this message translates to:
  /// **'Automatically receive transactions'**
  String get automaticallyReceiveTransactions;

  /// No description provided for @available.
  ///
  /// In en, this message translates to:
  /// **'Available'**
  String get available;

  /// No description provided for @availableBalanceMustBeAtLeast.
  ///
  /// In en, this message translates to:
  /// **'Your available balance must be at least {minValue}'**
  String availableBalanceMustBeAtLeast(String minValue);

  /// No description provided for @avgCaps.
  ///
  /// In en, this message translates to:
  /// **'AVG'**
  String get avgCaps;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @backedUp.
  ///
  /// In en, this message translates to:
  /// **'Backed Up'**
  String get backedUp;

  /// No description provided for @backedUpSeedInSafeLocation.
  ///
  /// In en, this message translates to:
  /// **'I have backed up my seed in a safe location'**
  String get backedUpSeedInSafeLocation;

  /// No description provided for @backup.
  ///
  /// In en, this message translates to:
  /// **'Backup'**
  String get backup;

  /// No description provided for @backUpNow.
  ///
  /// In en, this message translates to:
  /// **'Back Up Now'**
  String get backUpNow;

  /// No description provided for @backupRecommendedTakesSixtySeconds.
  ///
  /// In en, this message translates to:
  /// **'Backup recommended · Takes 60s'**
  String get backupRecommendedTakesSixtySeconds;

  /// No description provided for @backUpRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Back Up Recovery Phrase'**
  String get backUpRecoveryPhrase;

  /// No description provided for @backUpRecoveryPhraseToProtectFunds.
  ///
  /// In en, this message translates to:
  /// **'Back up your recovery phrase to protect your funds'**
  String get backUpRecoveryPhraseToProtectFunds;

  /// No description provided for @backupSeedEncryptedOrClearText.
  ///
  /// In en, this message translates to:
  /// **'Backup your seed using the syrius standard format JSON (encrypted, recommended) or show it on the screen (clear text, not recommended)'**
  String get backupSeedEncryptedOrClearText;

  /// No description provided for @backupWallet.
  ///
  /// In en, this message translates to:
  /// **'Backup wallet'**
  String get backupWallet;

  /// No description provided for @backUpYourWallet.
  ///
  /// In en, this message translates to:
  /// **'Back Up Your Wallet'**
  String get backUpYourWallet;

  /// No description provided for @balance.
  ///
  /// In en, this message translates to:
  /// **'Balance'**
  String get balance;

  /// No description provided for @balanceUnavailableForAddress.
  ///
  /// In en, this message translates to:
  /// **'Balance is unavailable for the selected address'**
  String get balanceUnavailableForAddress;

  /// No description provided for @beforeYouRevealRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Before you reveal your recovery phrase'**
  String get beforeYouRevealRecoveryPhrase;

  /// No description provided for @beneficiary.
  ///
  /// In en, this message translates to:
  /// **'Beneficiary'**
  String get beneficiary;

  /// No description provided for @beneficiaryAddress.
  ///
  /// In en, this message translates to:
  /// **'Beneficiary address'**
  String get beneficiaryAddress;

  /// No description provided for @biometricAuthenticationFailed.
  ///
  /// In en, this message translates to:
  /// **'Biometric authentication failed'**
  String get biometricAuthenticationFailed;

  /// No description provided for @biometricCredentialsInvalidatedEnterPassword.
  ///
  /// In en, this message translates to:
  /// **'Biometrics changed. Please enter your password to unlock.'**
  String get biometricCredentialsInvalidatedEnterPassword;

  /// No description provided for @biometricSetupSkippedEnableInSettings.
  ///
  /// In en, this message translates to:
  /// **'Biometric unlock wasn\'t enabled — you can turn it on anytime in Settings'**
  String get biometricSetupSkippedEnableInSettings;

  /// No description provided for @biometricUnlock.
  ///
  /// In en, this message translates to:
  /// **'Biometric unlock'**
  String get biometricUnlock;

  /// No description provided for @biometricUnlockDescription.
  ///
  /// In en, this message translates to:
  /// **'Unlock your wallet using Face ID, Touch ID, or fingerprint'**
  String get biometricUnlockDescription;

  /// No description provided for @block.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get block;

  /// No description provided for @blockAndDelegateShare.
  ///
  /// In en, this message translates to:
  /// **'{block}% block · {delegate}% delegate'**
  String blockAndDelegateShare(int block, int delegate);

  /// No description provided for @blockHash.
  ///
  /// In en, this message translates to:
  /// **'Block hash'**
  String get blockHash;

  /// No description provided for @blockPublished.
  ///
  /// In en, this message translates to:
  /// **'Block published'**
  String get blockPublished;

  /// No description provided for @blocksCount.
  ///
  /// In en, this message translates to:
  /// **'{count} blocks'**
  String blocksCount(int count);

  /// No description provided for @browse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get browse;

  /// No description provided for @budget.
  ///
  /// In en, this message translates to:
  /// **'Budget'**
  String get budget;

  /// No description provided for @build.
  ///
  /// In en, this message translates to:
  /// **'Build'**
  String get build;

  /// No description provided for @burn.
  ///
  /// In en, this message translates to:
  /// **'Burn'**
  String get burn;

  /// No description provided for @burnTokenIssueFee.
  ///
  /// In en, this message translates to:
  /// **'You will need to burn {amount} {symbol} to issue a token'**
  String burnTokenIssueFee(Object amount, Object symbol);

  /// No description provided for @burnable.
  ///
  /// In en, this message translates to:
  /// **'Burnable'**
  String get burnable;

  /// No description provided for @burnableToken.
  ///
  /// In en, this message translates to:
  /// **'Burnable by any holder'**
  String get burnableToken;

  /// No description provided for @burned.
  ///
  /// In en, this message translates to:
  /// **'burned'**
  String get burned;

  /// No description provided for @byAnyHolder.
  ///
  /// In en, this message translates to:
  /// **'By any holder'**
  String get byAnyHolder;

  /// No description provided for @cacheDeletionFailed.
  ///
  /// In en, this message translates to:
  /// **'Cache deletion failed'**
  String get cacheDeletionFailed;

  /// No description provided for @cameraQrScanner.
  ///
  /// In en, this message translates to:
  /// **'Camera QR Scanner'**
  String get cameraQrScanner;

  /// No description provided for @cameraQrScannerNotSupported.
  ///
  /// In en, this message translates to:
  /// **'Camera QR scanner is not supported on this platform'**
  String get cameraQrScannerNotSupported;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @cancelAndWithdraw.
  ///
  /// In en, this message translates to:
  /// **'Cancel and withdraw'**
  String get cancelAndWithdraw;

  /// No description provided for @cancelFusesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Cancel 1 fuse} other{Cancel {count} fuses}}'**
  String cancelFusesCount(int count);

  /// No description provided for @cancelPlasmaConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to cancel the Plasma fusion?'**
  String get cancelPlasmaConfirmation;

  /// No description provided for @cancelUnlockedStakeAndWithdrawZnn.
  ///
  /// In en, this message translates to:
  /// **'Cancel this unlocked stake and withdraw the ZNN back to this address?'**
  String get cancelUnlockedStakeAndWithdrawZnn;

  /// No description provided for @cancelable.
  ///
  /// In en, this message translates to:
  /// **'Cancelable'**
  String get cancelable;

  /// No description provided for @cancelledFusesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Cancelled 1 fuse} other{Cancelled {count} fuses}}'**
  String cancelledFusesCount(int count);

  /// No description provided for @cancelledOfTotalFusesFailed.
  ///
  /// In en, this message translates to:
  /// **'Cancelled {succeeded} of {total} fuses; {failed} failed.'**
  String cancelledOfTotalFusesFailed(int succeeded, int total, int failed);

  /// No description provided for @cannotJoinOwnSwap.
  ///
  /// In en, this message translates to:
  /// **'Cannot join a swap that you have started.'**
  String get cannotJoinOwnSwap;

  /// No description provided for @cannotJoinSwapExpiresTooSoon.
  ///
  /// In en, this message translates to:
  /// **'Cannot join swap. The swap will expire too soon for a safe swap.'**
  String get cannotJoinSwapExpiresTooSoon;

  /// No description provided for @cannotReuseAddressForSentinel.
  ///
  /// In en, this message translates to:
  /// **'If this address previously revoked a Sentinel, it cannot create a new Sentinel again. Use a different address before depositing QSR.'**
  String get cannotReuseAddressForSentinel;

  /// No description provided for @cannotWipeCustomDataPath.
  ///
  /// In en, this message translates to:
  /// **'Cannot wipe Chain 1 sync data while standalone znnd uses custom DataPath {path}. Manage that directory manually.'**
  String cannotWipeCustomDataPath(String path);

  /// No description provided for @cannotWipeSymlinkPath.
  ///
  /// In en, this message translates to:
  /// **'Cannot wipe chain data because {path} is a symbolic link. Remove the symbolic link and try again.'**
  String cannotWipeSymlinkPath(String path);

  /// No description provided for @chain.
  ///
  /// In en, this message translates to:
  /// **'Chain'**
  String get chain;

  /// No description provided for @chainAndClientNumber.
  ///
  /// In en, this message translates to:
  /// **'Chain {nodeChainId} · Client {clientChainId}'**
  String chainAndClientNumber(int nodeChainId, int clientChainId);

  /// No description provided for @chainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Chain identifier'**
  String get chainIdentifier;

  /// No description provided for @chainIdentifierMismatch.
  ///
  /// In en, this message translates to:
  /// **'Chain identifier mismatch'**
  String get chainIdentifierMismatch;

  /// No description provided for @chainIdentifierMismatchDetails.
  ///
  /// In en, this message translates to:
  /// **'Chain identifier mismatch\nClient chain identifier: {clientChainId}\nNode chain identifier: {nodeChainId}'**
  String chainIdentifierMismatchDetails(int clientChainId, int nodeChainId);

  /// No description provided for @chainIdentifierPreventsReplayAttacks.
  ///
  /// In en, this message translates to:
  /// **'The chain identifier is used in transaction signing to prevent replay attacks'**
  String get chainIdentifierPreventsReplayAttacks;

  /// No description provided for @chainConfigSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved embedded node configuration for Chain {chainId}'**
  String chainConfigSaved(int chainId);

  /// No description provided for @chainConfigSavedDetails.
  ///
  /// In en, this message translates to:
  /// **'Updated genesis and P2P seeder settings for Chain {chainId}.'**
  String chainConfigSavedDetails(int chainId);

  /// No description provided for @chainDataInUseByAnotherNode.
  ///
  /// In en, this message translates to:
  /// **'Cannot wipe chain data while another Zenon node process is using {path}. Stop the external node and try again.'**
  String chainDataInUseByAnotherNode(String path);

  /// No description provided for @chainDataPathInvalidType.
  ///
  /// In en, this message translates to:
  /// **'Chain data path is not a regular directory: {path}'**
  String chainDataPathInvalidType(String path);

  /// No description provided for @chainDataWipedAndResyncing.
  ///
  /// In en, this message translates to:
  /// **'Chain {chainId} data wiped; resyncing from genesis'**
  String chainDataWipedAndResyncing(int chainId);

  /// No description provided for @chainDataWipedDetails.
  ///
  /// In en, this message translates to:
  /// **'Cleared sync databases for Chain {chainId} while preserving wallet files and other chains.'**
  String chainDataWipedDetails(int chainId);

  /// No description provided for @chainNumber.
  ///
  /// In en, this message translates to:
  /// **'Chain {id}'**
  String chainNumber(int id);

  /// No description provided for @chainOneSharesDefaultZnndDataDirectory.
  ///
  /// In en, this message translates to:
  /// **'Note: Chain 1 uses the same default data directory as a standalone znnd node.'**
  String get chainOneSharesDefaultZnndDataDirectory;

  /// No description provided for @chainSyncDataWiped.
  ///
  /// In en, this message translates to:
  /// **'Chain {chainId} sync data wiped'**
  String chainSyncDataWiped(int chainId);

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @changePassword.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get changePassword;

  /// No description provided for @changeWalletPassword.
  ///
  /// In en, this message translates to:
  /// **'Change wallet password'**
  String get changeWalletPassword;

  /// No description provided for @changeWalletSecurityParameters.
  ///
  /// In en, this message translates to:
  /// **'Change the security parameters of the wallet'**
  String get changeWalletSecurityParameters;

  /// No description provided for @changedClientChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Successfully changed client chain identifier to {chainId}'**
  String changedClientChainIdentifier(int chainId);

  /// No description provided for @changedClientChainIdentifierFromTo.
  ///
  /// In en, this message translates to:
  /// **'Successfully changed client chain identifier from {oldChainId} to {newChainId}'**
  String changedClientChainIdentifierFromTo(int oldChainId, int newChainId);

  /// No description provided for @checkGithubReleasesPeriodically.
  ///
  /// In en, this message translates to:
  /// **'Check GitHub releases periodically for Syrius and embedded node updates.'**
  String get checkGithubReleasesPeriodically;

  /// No description provided for @checkPillarStatus.
  ///
  /// In en, this message translates to:
  /// **' to check the Pillar status'**
  String get checkPillarStatus;

  /// No description provided for @checkSentinelStatus.
  ///
  /// In en, this message translates to:
  /// **' to check the Sentinel status'**
  String get checkSentinelStatus;

  /// No description provided for @checkUpdate.
  ///
  /// In en, this message translates to:
  /// **'Check update'**
  String get checkUpdate;

  /// No description provided for @checkUpdatesForSyriusWallet.
  ///
  /// In en, this message translates to:
  /// **'Check updates for the Syrius wallet'**
  String get checkUpdatesForSyriusWallet;

  /// No description provided for @checked.
  ///
  /// In en, this message translates to:
  /// **'Checked'**
  String get checked;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking...'**
  String get checking;

  /// No description provided for @chooseHowToBackUp.
  ///
  /// In en, this message translates to:
  /// **'Choose how you want to back up your wallet so you can always recover access.'**
  String get chooseHowToBackUp;

  /// No description provided for @chooseYourDevice.
  ///
  /// In en, this message translates to:
  /// **'Choose your device'**
  String get chooseYourDevice;

  /// No description provided for @classicAnimationsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'The animations from the original Syrius wallet.'**
  String get classicAnimationsSubtitle;

  /// No description provided for @classicAnimationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Originals'**
  String get classicAnimationsTitle;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @clearAllNotifications.
  ///
  /// In en, this message translates to:
  /// **'Clear all notifications'**
  String get clearAllNotifications;

  /// No description provided for @clickOrPressAKeyToSkip.
  ///
  /// In en, this message translates to:
  /// **'Click or press a key to skip'**
  String get clickOrPressAKeyToSkip;

  /// No description provided for @clickOrPressKeyToSkip.
  ///
  /// In en, this message translates to:
  /// **'Click or press a key to skip'**
  String get clickOrPressKeyToSkip;

  /// No description provided for @clickToAddToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Click to add to favorites'**
  String get clickToAddToFavorites;

  /// No description provided for @clickToBrowseOrDragAndDropFile.
  ///
  /// In en, this message translates to:
  /// **'Click to browse or drag and drop a file'**
  String get clickToBrowseOrDragAndDropFile;

  /// No description provided for @clickToRemoveFromFavorites.
  ///
  /// In en, this message translates to:
  /// **'Click to remove from favorites'**
  String get clickToRemoveFromFavorites;

  /// No description provided for @clientAndNodeChainIdentifiers.
  ///
  /// In en, this message translates to:
  /// **'Client chain identifier: {clientChainId}\nNode chain identifier: {nodeChainId}'**
  String clientAndNodeChainIdentifiers(int clientChainId, int nodeChainId);

  /// No description provided for @clientChainDiffersFromNode.
  ///
  /// In en, this message translates to:
  /// **'Client chain {clientChainId} differs from connected node chain {nodeChainId}.'**
  String clientChainDiffersFromNode(int clientChainId, int nodeChainId);

  /// No description provided for @clientChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Client chain identifier'**
  String get clientChainIdentifier;

  /// No description provided for @clientChainIdentifierSelection.
  ///
  /// In en, this message translates to:
  /// **'Client chain identifier selection'**
  String get clientChainIdentifierSelection;

  /// No description provided for @clientHostname.
  ///
  /// In en, this message translates to:
  /// **'Client hostname'**
  String get clientHostname;

  /// No description provided for @clientLocalIpAddress.
  ///
  /// In en, this message translates to:
  /// **'Client local IP address'**
  String get clientLocalIpAddress;

  /// No description provided for @clientNumberOfProcessors.
  ///
  /// In en, this message translates to:
  /// **'Client number of processors'**
  String get clientNumberOfProcessors;

  /// No description provided for @clientOperatingSystem.
  ///
  /// In en, this message translates to:
  /// **'Client operating system'**
  String get clientOperatingSystem;

  /// No description provided for @clientOperatingSystemVersion.
  ///
  /// In en, this message translates to:
  /// **'Client operating system version'**
  String get clientOperatingSystemVersion;

  /// No description provided for @clipboardWatcherPreferenceStatus.
  ///
  /// In en, this message translates to:
  /// **'Clipboard watcher preference was {status}'**
  String clipboardWatcherPreferenceStatus(String status);

  /// No description provided for @clipboardWatcherStatus.
  ///
  /// In en, this message translates to:
  /// **'Clipboard watcher {status}'**
  String clipboardWatcherStatus(String status);

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @coin.
  ///
  /// In en, this message translates to:
  /// **'Coin'**
  String get coin;

  /// No description provided for @collect.
  ///
  /// In en, this message translates to:
  /// **'Collect'**
  String get collect;

  /// No description provided for @collectAll.
  ///
  /// In en, this message translates to:
  /// **'Collect all'**
  String get collectAll;

  /// No description provided for @collectPillarRewards.
  ///
  /// In en, this message translates to:
  /// **'Collect Pillar rewards'**
  String get collectPillarRewards;

  /// No description provided for @collectSentinelRewards.
  ///
  /// In en, this message translates to:
  /// **'Collect Sentinel rewards'**
  String get collectSentinelRewards;

  /// No description provided for @collectStakingRewards.
  ///
  /// In en, this message translates to:
  /// **'Collect staking rewards'**
  String get collectStakingRewards;

  /// No description provided for @community.
  ///
  /// In en, this message translates to:
  /// **'Community'**
  String get community;

  /// No description provided for @communityNode.
  ///
  /// In en, this message translates to:
  /// **'Community Node'**
  String get communityNode;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @configFileInvalidJson.
  ///
  /// In en, this message translates to:
  /// **'Config file is not a valid JSON object: {path}'**
  String configFileInvalidJson(String path);

  /// No description provided for @configFileStateConflict.
  ///
  /// In en, this message translates to:
  /// **'Unable to reconcile interrupted config update with {path}. Review config.json and .syrius-config-state.json before continuing.'**
  String configFileStateConflict(String path);

  /// No description provided for @configUpdatesApproved.
  ///
  /// In en, this message translates to:
  /// **'Config updates approved'**
  String get configUpdatesApproved;

  /// No description provided for @configureChain.
  ///
  /// In en, this message translates to:
  /// **'Configure chain'**
  String get configureChain;

  /// No description provided for @configureChainNumber.
  ///
  /// In en, this message translates to:
  /// **'Configure Chain {chainId}'**
  String configureChainNumber(int chainId);

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// Prompts the user to confirm the address for a hardware wallet account index.
  ///
  /// In en, this message translates to:
  /// **'Confirm address for account index: {index}'**
  String confirmAddressAccountIndex(int index);

  /// No description provided for @confirmNode.
  ///
  /// In en, this message translates to:
  /// **'Confirm node'**
  String get confirmNode;

  /// No description provided for @confirmOnLedgerAfterSend.
  ///
  /// In en, this message translates to:
  /// **'Confirm on the Ledger after Send.'**
  String get confirmOnLedgerAfterSend;

  /// No description provided for @confirmPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get confirmPassword;

  /// No description provided for @confirmScale.
  ///
  /// In en, this message translates to:
  /// **'Confirm scale'**
  String get confirmScale;

  /// No description provided for @confirmSeedWordsToContinue.
  ///
  /// In en, this message translates to:
  /// **'Confirm these words from your seed phrase to continue:'**
  String get confirmSeedWordsToContinue;

  /// No description provided for @confirmStake.
  ///
  /// In en, this message translates to:
  /// **'Confirm stake'**
  String get confirmStake;

  /// No description provided for @confirmTheme.
  ///
  /// In en, this message translates to:
  /// **'Confirm theme'**
  String get confirmTheme;

  /// No description provided for @confirmUpdateSharedConfig.
  ///
  /// In en, this message translates to:
  /// **'Your config.json contains standalone znnd settings ({settings}).\n\nContinuing will update config.json for this chain after saving a one-time backup at config.json.syrius-backup. Default Chain 1 leaves config.json untouched, and returning to default Chain 1 restores only the keys Syrius changed.'**
  String confirmUpdateSharedConfig(String settings);

  /// No description provided for @confirmYourIdentity.
  ///
  /// In en, this message translates to:
  /// **'Confirm your identity'**
  String get confirmYourIdentity;

  /// No description provided for @confirmYourSeed.
  ///
  /// In en, this message translates to:
  /// **'Confirm your seed'**
  String get confirmYourSeed;

  /// No description provided for @confirmedInMomentum.
  ///
  /// In en, this message translates to:
  /// **'Confirmed in momentum {height}'**
  String confirmedInMomentum(String height);

  /// No description provided for @connect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// No description provided for @connectAndUnlockYourDevice.
  ///
  /// In en, this message translates to:
  /// **'Please connect and unlock your device'**
  String get connectAndUnlockYourDevice;

  /// No description provided for @connectByLink.
  ///
  /// In en, this message translates to:
  /// **'Connect by link'**
  String get connectByLink;

  /// No description provided for @connectDeviceOverUsbAndScan.
  ///
  /// In en, this message translates to:
  /// **'Connect your device over USB and scan to verify address 1.'**
  String get connectDeviceOverUsbAndScan;

  /// No description provided for @connected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// No description provided for @connecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting...'**
  String get connecting;

  /// No description provided for @connectingToCommunityNode.
  ///
  /// In en, this message translates to:
  /// **'Connecting to a Zenon community node...'**
  String get connectingToCommunityNode;

  /// No description provided for @connectsToCommunityNodeByDefault.
  ///
  /// In en, this message translates to:
  /// **'By default, Syrius connects to a public community node (my.hc1node.com, node.zenonhub.io, or node.atsocy.com), which can see your IP address and derived addresses. You can switch nodes anytime in Settings → Node Management.'**
  String get connectsToCommunityNodeByDefault;

  /// No description provided for @connectionCouldNotBeEstablished.
  ///
  /// In en, this message translates to:
  /// **'Connection could not be established to {node}'**
  String connectionCouldNotBeEstablished(String node);

  /// No description provided for @connectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed'**
  String get connectionFailed;

  /// No description provided for @consumeZnnToSubmitProject.
  ///
  /// In en, this message translates to:
  /// **'Consume {amount} {symbol} to submit the project'**
  String consumeZnnToSubmitProject(String amount, String symbol);

  /// No description provided for @contacts.
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get contacts;

  /// No description provided for @continueText.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueText;

  /// No description provided for @copiedToClipboard.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copiedToClipboard;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @copyAddress.
  ///
  /// In en, this message translates to:
  /// **'Copy address'**
  String get copyAddress;

  /// No description provided for @copyDepositId.
  ///
  /// In en, this message translates to:
  /// **'Copy deposit ID'**
  String get copyDepositId;

  /// No description provided for @copyForThem.
  ///
  /// In en, this message translates to:
  /// **'Copy for them'**
  String get copyForThem;

  /// No description provided for @copyImage.
  ///
  /// In en, this message translates to:
  /// **'Copy image'**
  String get copyImage;

  /// No description provided for @copyPaymentLink.
  ///
  /// In en, this message translates to:
  /// **'Copy payment link'**
  String get copyPaymentLink;

  /// No description provided for @copyPaymentRequest.
  ///
  /// In en, this message translates to:
  /// **'Copy payment request'**
  String get copyPaymentRequest;

  /// No description provided for @couldNotEnableScreenProtection.
  ///
  /// In en, this message translates to:
  /// **'Unable to enable screen capture protection. Recovery phrase will not be shown.'**
  String get couldNotEnableScreenProtection;

  /// No description provided for @couldNotOpenDataFolder.
  ///
  /// In en, this message translates to:
  /// **'Could not open data folder'**
  String get couldNotOpenDataFolder;

  /// No description provided for @couldNotOpenFolderPath.
  ///
  /// In en, this message translates to:
  /// **'Could not open folder: {path}'**
  String couldNotOpenFolderPath(String path);

  /// No description provided for @couldNotReconnectToNode.
  ///
  /// In en, this message translates to:
  /// **'Could not reconnect to {node}'**
  String couldNotReconnectToNode(String node);

  /// No description provided for @couldNotSaveBackupStatus.
  ///
  /// In en, this message translates to:
  /// **'Could not save your backup status. Please try again.'**
  String get couldNotSaveBackupStatus;

  /// No description provided for @couldNotSend.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send {amount} {symbol} to {recipient}'**
  String couldNotSend(Object amount, Object recipient, Object symbol);

  /// No description provided for @countOfTotal.
  ///
  /// In en, this message translates to:
  /// **'{count} of {total}'**
  String countOfTotal(int count, int total);

  /// Progress counter showing how many items have been completed out of a total.
  ///
  /// In en, this message translates to:
  /// **'{count} of {total} done.'**
  String countOfTotalDone(int count, int total);

  /// No description provided for @counterparty.
  ///
  /// In en, this message translates to:
  /// **'Counterparty'**
  String get counterparty;

  /// No description provided for @counterpartyAddress.
  ///
  /// In en, this message translates to:
  /// **'Counterparty address'**
  String get counterpartyAddress;

  /// No description provided for @counterpartyDepositId.
  ///
  /// In en, this message translates to:
  /// **'Counterparty deposit ID'**
  String get counterpartyDepositId;

  /// No description provided for @counterpartyFundedOpenDetailsToComplete.
  ///
  /// In en, this message translates to:
  /// **'Counterparty funded. Open Details to complete the swap.'**
  String get counterpartyFundedOpenDetailsToComplete;

  /// Explains how many hours the counterparty has to complete a swap.
  ///
  /// In en, this message translates to:
  /// **'The counterparty will have <highlight>~{hours} hour</highlight> to complete the swap.'**
  String counterpartyTimeToCompleteSwap(int hours);

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @createAnotherPhase.
  ///
  /// In en, this message translates to:
  /// **'Create another phase'**
  String get createAnotherPhase;

  /// No description provided for @createAnotherProject.
  ///
  /// In en, this message translates to:
  /// **'Create another project'**
  String get createAnotherProject;

  /// No description provided for @createAnotherToken.
  ///
  /// In en, this message translates to:
  /// **'Create another Token'**
  String get createAnotherToken;

  /// No description provided for @createPasswordEncryptedBackupFile.
  ///
  /// In en, this message translates to:
  /// **'Create a password-encrypted backup file you can store offline.'**
  String get createPasswordEncryptedBackupFile;

  /// No description provided for @createPhase.
  ///
  /// In en, this message translates to:
  /// **'Create phase'**
  String get createPhase;

  /// No description provided for @createPhaseForYourProject.
  ///
  /// In en, this message translates to:
  /// **'Create a phase for your project. The project can be divided into several phases. You will unlock the funds if you get enough votes from the Pillars.'**
  String get createPhaseForYourProject;

  /// No description provided for @createPillarDescription.
  ///
  /// In en, this message translates to:
  /// **'Start the process of deploying a Pillar Node in the network'**
  String get createPillarDescription;

  /// No description provided for @createPillarTitle.
  ///
  /// In en, this message translates to:
  /// **'Create Pillar'**
  String get createPillarTitle;

  /// No description provided for @createProject.
  ///
  /// In en, this message translates to:
  /// **'Create project'**
  String get createProject;

  /// No description provided for @createSentinelDescription.
  ///
  /// In en, this message translates to:
  /// **'Start the process of deploying a Sentinel Node in the network'**
  String get createSentinelDescription;

  /// No description provided for @createStake.
  ///
  /// In en, this message translates to:
  /// **'create stake'**
  String get createStake;

  /// No description provided for @createStakeDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about staking per wallet address. Choose the duration and the amount in {kZnnCoinSymbol} for staking in order to receive {kQsrCoinSymbol}'**
  String createStakeDescription(Object kQsrCoinSymbol, Object kZnnCoinSymbol);

  /// No description provided for @createStakeTitle.
  ///
  /// In en, this message translates to:
  /// **'Create Stake'**
  String get createStakeTitle;

  /// No description provided for @createToken.
  ///
  /// In en, this message translates to:
  /// **'Create Token'**
  String get createToken;

  /// No description provided for @createTokenDescription.
  ///
  /// In en, this message translates to:
  /// **'Create a token following the ZTS specification'**
  String get createTokenDescription;

  /// No description provided for @createTokenTitle.
  ///
  /// In en, this message translates to:
  /// **'Create Token'**
  String get createTokenTitle;

  /// No description provided for @createWallet.
  ///
  /// In en, this message translates to:
  /// **'Create wallet'**
  String get createWallet;

  /// No description provided for @createWalletPassword.
  ///
  /// In en, this message translates to:
  /// **'Create a wallet password'**
  String get createWalletPassword;

  /// No description provided for @created.
  ///
  /// In en, this message translates to:
  /// **'Created'**
  String get created;

  /// No description provided for @createdWithDate.
  ///
  /// In en, this message translates to:
  /// **'Created {date}'**
  String createdWithDate(String date);

  /// No description provided for @creatingProjectConsumesZnn.
  ///
  /// In en, this message translates to:
  /// **'Creating a project consumes {amount} {symbol} that goes to the Accelerator'**
  String creatingProjectConsumesZnn(String amount, String symbol);

  /// No description provided for @creatingYourWallet.
  ///
  /// In en, this message translates to:
  /// **'Creating your wallet…'**
  String get creatingYourWallet;

  /// No description provided for @currentAmounts.
  ///
  /// In en, this message translates to:
  /// **'This card displays the current {kZnnCoinSymbol} and {kQsrCoinSymbol} amounts for the selected address'**
  String currentAmounts(Object kQsrCoinSymbol, Object kZnnCoinSymbol);

  /// No description provided for @currentClientChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Current client chain identifier is {chainId}'**
  String currentClientChainIdentifier(int chainId);

  /// No description provided for @currentPassword.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get currentPassword;

  /// No description provided for @currentPillarSlotFee.
  ///
  /// In en, this message translates to:
  /// **'Current Pillar Slot fee\n{coins} {kQsrCoinSymbol}'**
  String currentPillarSlotFee(Object coins, Object kQsrCoinSymbol);

  /// No description provided for @currentSentinelSlotFee.
  ///
  /// In en, this message translates to:
  /// **'Current Sentinel Slot fee\n{coins} {kQsrCoinSymbol}'**
  String currentSentinelSlotFee(Object coins, Object kQsrCoinSymbol);

  /// No description provided for @customDataPathWithValue.
  ///
  /// In en, this message translates to:
  /// **'Custom DataPath ({path})'**
  String customDataPathWithValue(String path);

  /// No description provided for @customGenesisAndSeedersHint.
  ///
  /// In en, this message translates to:
  /// **'Leave Genesis empty to auto-detect {defaultGenesisPath}. Enter one enode:// URL per line for optional custom P2P seeders.'**
  String customGenesisAndSeedersHint(String defaultGenesisPath);

  /// No description provided for @customId.
  ///
  /// In en, this message translates to:
  /// **'Custom ID'**
  String get customId;

  /// No description provided for @customWalletPathWithValue.
  ///
  /// In en, this message translates to:
  /// **'Custom WalletPath ({path})'**
  String customWalletPathWithValue(String path);

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @data.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get data;

  /// No description provided for @date.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get date;

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} d ago'**
  String daysAgo(int count);

  /// No description provided for @daysCount.
  ///
  /// In en, this message translates to:
  /// **'{count} days'**
  String daysCount(int count);

  /// No description provided for @daysShortCount.
  ///
  /// In en, this message translates to:
  /// **'{count} d'**
  String daysShortCount(int count);

  /// No description provided for @decimals.
  ///
  /// In en, this message translates to:
  /// **'{number} decimals'**
  String decimals(Object number);

  /// No description provided for @decimalsLabel.
  ///
  /// In en, this message translates to:
  /// **'Decimals'**
  String get decimalsLabel;

  /// No description provided for @decline.
  ///
  /// In en, this message translates to:
  /// **'Decline'**
  String get decline;

  /// No description provided for @defaultChainOneLeavesConfigUntouched.
  ///
  /// In en, this message translates to:
  /// **'Default Chain 1 leaves config.json untouched. Switching to custom chains or overrides creates a one-time backup at config.json.syrius-backup.'**
  String get defaultChainOneLeavesConfigUntouched;

  /// No description provided for @defaultLabel.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get defaultLabel;

  /// No description provided for @detectedSettingsList.
  ///
  /// In en, this message translates to:
  /// **'Detected settings: {settings}.'**
  String detectedSettingsList(String settings);

  /// No description provided for @delegateKey.
  ///
  /// In en, this message translates to:
  /// **'DELEGATE'**
  String get delegateKey;

  /// No description provided for @delegateToPillar.
  ///
  /// In en, this message translates to:
  /// **'Delegate to a pillar'**
  String get delegateToPillar;

  /// No description provided for @delegated.
  ///
  /// In en, this message translates to:
  /// **'Delegated'**
  String get delegated;

  /// No description provided for @delegatedTo.
  ///
  /// In en, this message translates to:
  /// **'Delegated to'**
  String get delegatedTo;

  /// No description provided for @delegation.
  ///
  /// In en, this message translates to:
  /// **'Delegation'**
  String get delegation;

  /// No description provided for @delegationPercentageGiven.
  ///
  /// In en, this message translates to:
  /// **'Delegation percentage given: {percentage}'**
  String delegationPercentageGiven(Object percentage);

  /// No description provided for @delegationReward.
  ///
  /// In en, this message translates to:
  /// **'Delegation reward'**
  String get delegationReward;

  /// No description provided for @delegationStats.
  ///
  /// In en, this message translates to:
  /// **'Delegation Stats'**
  String get delegationStats;

  /// No description provided for @delegationStatsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the amount of {kZnnCoinSymbol} and the name of the Pillar that you delegated to'**
  String delegationStatsDescription(Object kZnnCoinSymbol);

  /// No description provided for @delegators.
  ///
  /// In en, this message translates to:
  /// **'Delegators: {number}'**
  String delegators(Object number);

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @deleteAllNotificationsCannotBeUndone.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete all notifications? This action cannot be undone.'**
  String get deleteAllNotificationsCannotBeUndone;

  /// No description provided for @deleteCache.
  ///
  /// In en, this message translates to:
  /// **'Delete cache'**
  String get deleteCache;

  /// No description provided for @deleteLocalSyncDatabasesKeepRemote.
  ///
  /// In en, this message translates to:
  /// **'This will delete only the local embedded node sync databases (nom, consensus, network, log, network-private-key, LOCK) for Chain {chainId} inside:\n\n{dataPath}\n\nYour wallet files, app cache, config.json, genesis.json, and all other chains\' data will be preserved. Your current remote node connection will remain active; the embedded node will not start until you switch to it.'**
  String deleteLocalSyncDatabasesKeepRemote(int chainId, String dataPath);

  /// No description provided for @deleteNode.
  ///
  /// In en, this message translates to:
  /// **'Delete node'**
  String get deleteNode;

  /// No description provided for @deleteNodeConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete {node} from the list of nodes? This action can\'t be undone.'**
  String deleteNodeConfirmation(String node);

  /// No description provided for @deleteNotification.
  ///
  /// In en, this message translates to:
  /// **'Delete notification'**
  String get deleteNotification;

  /// No description provided for @deleteSwap.
  ///
  /// In en, this message translates to:
  /// **'Delete swap'**
  String get deleteSwap;

  /// No description provided for @deleteSwapCannotBeUndone.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete this swap? This action cannot be undone.'**
  String get deleteSwapCannotBeUndone;

  /// No description provided for @deleteWalletCacheAndCloseApp.
  ///
  /// In en, this message translates to:
  /// **'This option will delete the wallet cache and close the application'**
  String get deleteWalletCacheAndCloseApp;

  /// No description provided for @deletesEncryptedWalletFileFromComputer.
  ///
  /// In en, this message translates to:
  /// **'This deletes the encrypted wallet file from this computer. You will need the seed phrase or a Seed Vault to recover it.'**
  String get deletesEncryptedWalletFileFromComputer;

  /// No description provided for @deposit.
  ///
  /// In en, this message translates to:
  /// **'Deposit'**
  String get deposit;

  /// No description provided for @depositAddressNotInWalletAddresses.
  ///
  /// In en, this message translates to:
  /// **'The deposit address is not in your wallet addresses. If you created this deposit from another address in this wallet, generate additional addresses in Settings and try again.'**
  String get depositAddressNotInWalletAddresses;

  /// No description provided for @depositAlreadyUsedInSwap.
  ///
  /// In en, this message translates to:
  /// **'This deposit is already used in another swap.'**
  String get depositAlreadyUsedInSwap;

  /// No description provided for @depositDoesNotBelongToYou.
  ///
  /// In en, this message translates to:
  /// **'The deposit does not belong to you.'**
  String get depositDoesNotBelongToYou;

  /// No description provided for @depositDurationTooLong.
  ///
  /// In en, this message translates to:
  /// **'The deposit\'s duration is too long. Expected {maxHours} hours at most.'**
  String depositDurationTooLong(int maxHours);

  /// No description provided for @depositExpired.
  ///
  /// In en, this message translates to:
  /// **'This deposit has expired.'**
  String get depositExpired;

  /// No description provided for @depositExpiresIn.
  ///
  /// In en, this message translates to:
  /// **'Deposit expires in'**
  String get depositExpiresIn;

  /// No description provided for @depositExpiresTooSoonForSafeSwap.
  ///
  /// In en, this message translates to:
  /// **'This deposit will expire too soon for a safe swap.'**
  String get depositExpiresTooSoonForSafeSwap;

  /// No description provided for @depositHashlockAlreadyUsedInSwap.
  ///
  /// In en, this message translates to:
  /// **'The deposit\'s hashlock is already used in another swap.'**
  String get depositHashlockAlreadyUsedInSwap;

  /// No description provided for @depositId.
  ///
  /// In en, this message translates to:
  /// **'Deposit ID'**
  String get depositId;

  /// No description provided for @depositIdProvidedByCounterparty.
  ///
  /// In en, this message translates to:
  /// **'Deposit ID provided by the counterparty'**
  String get depositIdProvidedByCounterparty;

  /// No description provided for @depositLockedUntil.
  ///
  /// In en, this message translates to:
  /// **'The deposit is locked until {expirationDate}.'**
  String depositLockedUntil(String expirationDate);

  /// No description provided for @depositNotIntendedForYou.
  ///
  /// In en, this message translates to:
  /// **'This deposit is not intended for you.'**
  String get depositNotIntendedForYou;

  /// No description provided for @depositQsr.
  ///
  /// In en, this message translates to:
  /// **'Deposit QSR'**
  String get depositQsr;

  /// No description provided for @deposited.
  ///
  /// In en, this message translates to:
  /// **'{kQsrCoinSymbol} deposited'**
  String deposited(Object kQsrCoinSymbol);

  /// No description provided for @depositedAmount.
  ///
  /// In en, this message translates to:
  /// **'Deposited amount'**
  String get depositedAmount;

  /// No description provided for @depositedAmountReclaimed.
  ///
  /// In en, this message translates to:
  /// **'Deposited amount (reclaimed)'**
  String get depositedAmountReclaimed;

  /// No description provided for @depositedCoinWillBurn.
  ///
  /// In en, this message translates to:
  /// **'All the deposited {kQsrCoinSymbol} will be burned in order to create the Pillar Slot'**
  String depositedCoinWillBurn(Object kQsrCoinSymbol);

  /// No description provided for @depositedLowercase.
  ///
  /// In en, this message translates to:
  /// **'deposited'**
  String get depositedLowercase;

  /// No description provided for @depositedText.
  ///
  /// In en, this message translates to:
  /// **'Deposited'**
  String get depositedText;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @desktopNotifications.
  ///
  /// In en, this message translates to:
  /// **'Desktop notifications'**
  String get desktopNotifications;

  /// No description provided for @desktopNotificationsPreferenceStatus.
  ///
  /// In en, this message translates to:
  /// **'Desktop notifications preference was {status}'**
  String desktopNotificationsPreferenceStatus(String status);

  /// No description provided for @desktopNotificationsStatus.
  ///
  /// In en, this message translates to:
  /// **'Desktop notifications {status}'**
  String desktopNotificationsStatus(String status);

  /// No description provided for @detailedInfoAboutWalletComponents.
  ///
  /// In en, this message translates to:
  /// **'Detailed information about wallet components'**
  String get detailedInfoAboutWalletComponents;

  /// No description provided for @detailedInfoAboutYourProject.
  ///
  /// In en, this message translates to:
  /// **'Detailed information about your project'**
  String get detailedInfoAboutYourProject;

  /// No description provided for @details.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get details;

  /// No description provided for @device.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get device;

  /// No description provided for @deviceNotConnectedTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Not connected, please connect the device and try again.'**
  String get deviceNotConnectedTryAgain;

  /// No description provided for @disableMinting.
  ///
  /// In en, this message translates to:
  /// **'Disable minting'**
  String get disableMinting;

  /// No description provided for @disableMintingForSymbolPermanent.
  ///
  /// In en, this message translates to:
  /// **'Disabling minting for {symbol} is permanent and cannot be undone. Once disabled, minting cannot be re-enabled on-chain.'**
  String disableMintingForSymbolPermanent(String symbol);

  /// No description provided for @disableMintingPermanently.
  ///
  /// In en, this message translates to:
  /// **'Disable minting permanently?'**
  String get disableMintingPermanently;

  /// No description provided for @disabled.
  ///
  /// In en, this message translates to:
  /// **'disabled'**
  String get disabled;

  /// No description provided for @disablingMintingCannotBeUndone.
  ///
  /// In en, this message translates to:
  /// **'Disabling minting is permanent and cannot be undone.'**
  String get disablingMintingCannotBeUndone;

  /// No description provided for @disassemble.
  ///
  /// In en, this message translates to:
  /// **'DISASSEMBLE'**
  String get disassemble;

  /// No description provided for @disassemblePillarPermanentlyRevokes.
  ///
  /// In en, this message translates to:
  /// **'Disassemble Pillar \"{name}\"? This permanently revokes the Pillar and unlocks the 15,000 ZNN collateral. Burned QSR is not returned.'**
  String disassemblePillarPermanentlyRevokes(String name);

  /// No description provided for @disassemblePillarToUnlockCoin.
  ///
  /// In en, this message translates to:
  /// **'You will be able to unlock the {kZnnCoinSymbol} if you choose to disassemble the Pillar'**
  String disassemblePillarToUnlockCoin(Object kZnnCoinSymbol);

  /// No description provided for @disassembleSentinelPermanentlyRevokes.
  ///
  /// In en, this message translates to:
  /// **'Disassemble this Sentinel? This permanently revokes the Sentinel and unlocks its 5,000 ZNN and 50,000 QSR. This address cannot be reused to register another Sentinel.'**
  String get disassembleSentinelPermanentlyRevokes;

  /// No description provided for @disassembleSentinelToUnlockCoin.
  ///
  /// In en, this message translates to:
  /// **'You will be able to unlock the {kZnnCoinSymbol} if you choose to disassemble the Sentinel'**
  String disassembleSentinelToUnlockCoin(Object kZnnCoinSymbol);

  /// No description provided for @disconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// No description provided for @disconnectedFromNode.
  ///
  /// In en, this message translates to:
  /// **'Disconnected from node'**
  String get disconnectedFromNode;

  /// No description provided for @dismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get dismiss;

  /// No description provided for @display.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get display;

  /// No description provided for @displaysAccountChainInformation.
  ///
  /// In en, this message translates to:
  /// **'This card displays information regarding the account-chain for the specified address'**
  String get displaysAccountChainInformation;

  /// No description provided for @displaysConnectedNetworkPeers.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about connected network peers'**
  String get displaysConnectedNetworkPeers;

  /// No description provided for @displaysWalletNotificationsDetails.
  ///
  /// In en, this message translates to:
  /// **'This card displays detailed information regarding the wallet notifications'**
  String get displaysWalletNotificationsDetails;

  /// No description provided for @displaysZenonCommunityResources.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about Zenon community resources'**
  String get displaysZenonCommunityResources;

  /// No description provided for @docsExplorersCommunity.
  ///
  /// In en, this message translates to:
  /// **'Docs, explorers, community'**
  String get docsExplorersCommunity;

  /// No description provided for @documentation.
  ///
  /// In en, this message translates to:
  /// **'Documentation'**
  String get documentation;

  /// No description provided for @dollarValues.
  ///
  /// In en, this message translates to:
  /// **'Dollar values'**
  String get dollarValues;

  /// No description provided for @domain.
  ///
  /// In en, this message translates to:
  /// **'Domain'**
  String get domain;

  /// No description provided for @donate.
  ///
  /// In en, this message translates to:
  /// **'Donate'**
  String get donate;

  /// No description provided for @donationAddress.
  ///
  /// In en, this message translates to:
  /// **'Donation address'**
  String get donationAddress;

  /// No description provided for @donationAmountMustBePositive.
  ///
  /// In en, this message translates to:
  /// **'Donation amount must be greater than zero'**
  String get donationAmountMustBePositive;

  /// No description provided for @donationDetails.
  ///
  /// In en, this message translates to:
  /// **'Donation details'**
  String get donationDetails;

  /// No description provided for @donationSubmitted.
  ///
  /// In en, this message translates to:
  /// **'Donation submitted'**
  String get donationSubmitted;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @down.
  ///
  /// In en, this message translates to:
  /// **'Down'**
  String get down;

  /// No description provided for @downloadAndVerify.
  ///
  /// In en, this message translates to:
  /// **'Download and verify'**
  String get downloadAndVerify;

  /// No description provided for @dragAndDropWordsCorrectOrder.
  ///
  /// In en, this message translates to:
  /// **'Drag & drop the words in the correct order'**
  String get dragAndDropWordsCorrectOrder;

  /// No description provided for @dragAndDropWordsOnEmptyOrIncorrect.
  ///
  /// In en, this message translates to:
  /// **'You can drag & drop words on empty boxes or incorrect words'**
  String get dragAndDropWordsOnEmptyOrIncorrect;

  /// No description provided for @dualCoinStats.
  ///
  /// In en, this message translates to:
  /// **'Dual Coin Stats'**
  String get dualCoinStats;

  /// No description provided for @dualCoinStatsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the circulating {kZnnCoinSymbol} and {kQsrCoinSymbol} supply from the network'**
  String dualCoinStatsDescription(Object kQsrCoinSymbol, Object kZnnCoinSymbol);

  /// No description provided for @dumpMnemonic.
  ///
  /// In en, this message translates to:
  /// **'Dump Mnemonic'**
  String get dumpMnemonic;

  /// No description provided for @duration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration;

  /// No description provided for @dustTransferArrivedAgo.
  ///
  /// In en, this message translates to:
  /// **'A dust transfer from this address arrived {when} ago.'**
  String dustTransferArrivedAgo(String when);

  /// No description provided for @eachProjectComprisedOfPhases.
  ///
  /// In en, this message translates to:
  /// **'Each project can be comprised of one or more phases. Each phase needs to be voted. Phases can be updated by the owner of the project to reflect current progress of the project.'**
  String get eachProjectComprisedOfPhases;

  /// No description provided for @earlier.
  ///
  /// In en, this message translates to:
  /// **'Earlier'**
  String get earlier;

  /// No description provided for @earn.
  ///
  /// In en, this message translates to:
  /// **'Earn'**
  String get earn;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @editContact.
  ///
  /// In en, this message translates to:
  /// **'Edit contact'**
  String get editContact;

  /// No description provided for @editNode.
  ///
  /// In en, this message translates to:
  /// **'Edit node'**
  String get editNode;

  /// No description provided for @embeddedNode.
  ///
  /// In en, this message translates to:
  /// **'Embedded node'**
  String get embeddedNode;

  /// No description provided for @embeddedNodeIsStopping.
  ///
  /// In en, this message translates to:
  /// **'The Embedded Node is stopping'**
  String get embeddedNodeIsStopping;

  /// No description provided for @embeddedNodeNotSupportedOnMobile.
  ///
  /// In en, this message translates to:
  /// **'Embedded node is not supported on mobile'**
  String get embeddedNodeNotSupportedOnMobile;

  /// No description provided for @embeddedNodeRestarted.
  ///
  /// In en, this message translates to:
  /// **'Embedded node restarted'**
  String get embeddedNodeRestarted;

  /// No description provided for @embeddedNodeRestartedForChain.
  ///
  /// In en, this message translates to:
  /// **'Embedded node restarted on Chain {chainId}.'**
  String embeddedNodeRestartedForChain(int chainId);

  /// No description provided for @embeddedNodeStillStopping.
  ///
  /// In en, this message translates to:
  /// **'The embedded node is still stopping. Wait for it to stop and try again.'**
  String get embeddedNodeStillStopping;

  /// No description provided for @embeddedNodeSyncExplanation.
  ///
  /// In en, this message translates to:
  /// **'By default Syrius connects to its own built-in full node, which is called the Embedded Node. It may take up to 24 hours to fully sync the network via the embedded node. During this time, you cannot send or receive transactions.\n\nIf you want to get started right away, please connect to a community node.'**
  String get embeddedNodeSyncExplanation;

  /// No description provided for @embeddedNodeValidatesTransactions.
  ///
  /// In en, this message translates to:
  /// **'The Embedded Node validates all network transactions\nIt may take several hours to fully sync with the network'**
  String get embeddedNodeValidatesTransactions;

  /// No description provided for @empty.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get empty;

  /// No description provided for @emptyAccountChain.
  ///
  /// In en, this message translates to:
  /// **'Empty account-chain'**
  String get emptyAccountChain;

  /// No description provided for @emptyBalance.
  ///
  /// In en, this message translates to:
  /// **'Empty balance'**
  String get emptyBalance;

  /// No description provided for @emptyBalanceOnSelectedAddress.
  ///
  /// In en, this message translates to:
  /// **'Empty balance on the selected address'**
  String get emptyBalanceOnSelectedAddress;

  /// No description provided for @enableClipboardWatcher.
  ///
  /// In en, this message translates to:
  /// **'Enable clipboard watcher'**
  String get enableClipboardWatcher;

  /// No description provided for @enableDesktopNotifications.
  ///
  /// In en, this message translates to:
  /// **'Enable desktop notifications'**
  String get enableDesktopNotifications;

  /// No description provided for @enabled.
  ///
  /// In en, this message translates to:
  /// **'enabled'**
  String get enabled;

  /// No description provided for @enableFaceIdOrBiometrics.
  ///
  /// In en, this message translates to:
  /// **'Enable Face ID / Biometrics'**
  String get enableFaceIdOrBiometrics;

  /// No description provided for @encryptedConnection.
  ///
  /// In en, this message translates to:
  /// **'Encrypted connection'**
  String get encryptedConnection;

  /// No description provided for @encryptedFileOfSeed.
  ///
  /// In en, this message translates to:
  /// **'An encrypted file of the seed'**
  String get encryptedFileOfSeed;

  /// No description provided for @encryptingKeystoreDerivingFirstAddress.
  ///
  /// In en, this message translates to:
  /// **'Encrypting your keystore and deriving your first address.'**
  String get encryptingKeystoreDerivingFirstAddress;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @englishOnlyLanguageAvailable.
  ///
  /// In en, this message translates to:
  /// **'English is the only language currently available'**
  String get englishOnlyLanguageAvailable;

  /// No description provided for @enoughForAboutSends.
  ///
  /// In en, this message translates to:
  /// **'Enough for about {count} sends'**
  String enoughForAboutSends(Object count);

  /// No description provided for @enterAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter an address'**
  String get enterAddress;

  /// No description provided for @enterMessage.
  ///
  /// In en, this message translates to:
  /// **'Enter message'**
  String get enterMessage;

  /// No description provided for @enterNomAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter NoM address'**
  String get enterNomAddress;

  /// No description provided for @enterPasswordToAccessWallet.
  ///
  /// In en, this message translates to:
  /// **'Enter the password to access the wallet'**
  String get enterPasswordToAccessWallet;

  /// No description provided for @enterPasswordToEnableBiometrics.
  ///
  /// In en, this message translates to:
  /// **'Enter your wallet password to enable biometric unlock'**
  String get enterPasswordToEnableBiometrics;

  /// No description provided for @enterPublicKey.
  ///
  /// In en, this message translates to:
  /// **'Enter public key'**
  String get enterPublicKey;

  /// No description provided for @enterSignature.
  ///
  /// In en, this message translates to:
  /// **'Enter signature'**
  String get enterSignature;

  /// No description provided for @enterSignedHash.
  ///
  /// In en, this message translates to:
  /// **'Enter signed hash'**
  String get enterSignedHash;

  /// No description provided for @enterStrongSeedVaultKey.
  ///
  /// In en, this message translates to:
  /// **'Please enter a strong Seed Vault Key to encrypt your Seed'**
  String get enterStrongSeedVaultKey;

  /// No description provided for @enterText.
  ///
  /// In en, this message translates to:
  /// **'Enter text'**
  String get enterText;

  /// No description provided for @enterValidAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid amount'**
  String get enterValidAmount;

  /// No description provided for @enterValidDomainWithoutProtocol.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid domain without protocol (e.g. example.com)'**
  String get enterValidDomainWithoutProtocol;

  /// No description provided for @enterWalletPasswordToContinueBackup.
  ///
  /// In en, this message translates to:
  /// **'Enter your wallet password to continue with your backup.'**
  String get enterWalletPasswordToContinueBackup;

  /// No description provided for @enterWalletPasswordToDumpMnemonic.
  ///
  /// In en, this message translates to:
  /// **'Enter the wallet password to dump the mnemonic'**
  String get enterWalletPasswordToDumpMnemonic;

  /// No description provided for @enterWholeNumberAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number amount'**
  String get enterWholeNumberAmount;

  /// No description provided for @eraseAfterFailedPasswordAttempts.
  ///
  /// In en, this message translates to:
  /// **'Erase after {attempts} failed password attempts'**
  String eraseAfterFailedPasswordAttempts(int attempts);

  /// No description provided for @eraseWalletFilesMakeSureBackup.
  ///
  /// In en, this message translates to:
  /// **'This option will erase the wallet files. Make sure you have a backup first'**
  String get eraseWalletFilesMakeSureBackup;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get error;

  /// No description provided for @errorAccessingWalletForBackup.
  ///
  /// In en, this message translates to:
  /// **'Error while accessing wallet for backup'**
  String get errorAccessingWalletForBackup;

  /// No description provided for @errorActivatingSpork.
  ///
  /// In en, this message translates to:
  /// **'Error activating spork'**
  String get errorActivatingSpork;

  /// No description provided for @errorAddingNewNode.
  ///
  /// In en, this message translates to:
  /// **'Error while adding new node'**
  String get errorAddingNewNode;

  /// No description provided for @errorAddingTokenToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Error adding {name} token to favorites'**
  String errorAddingTokenToFavorites(Object name);

  /// No description provided for @errorBurningZts.
  ///
  /// In en, this message translates to:
  /// **'Error while trying to burn ZTS'**
  String get errorBurningZts;

  /// No description provided for @errorChangingAddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while changing the address label'**
  String get errorChangingAddressLabel;

  /// No description provided for @errorChangingClipboardWatcher.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while changing clipboard watcher preference'**
  String get errorChangingClipboardWatcher;

  /// No description provided for @errorChangingPassword.
  ///
  /// In en, this message translates to:
  /// **'An error occurred while trying to change password'**
  String get errorChangingPassword;

  /// No description provided for @errorClearingNotifications.
  ///
  /// In en, this message translates to:
  /// **'Error while clearing notifications'**
  String get errorClearingNotifications;

  /// No description provided for @errorCollectingPillarRewards.
  ///
  /// In en, this message translates to:
  /// **'Error while collecting Pillar rewards'**
  String get errorCollectingPillarRewards;

  /// No description provided for @errorCollectingSentinelRewards.
  ///
  /// In en, this message translates to:
  /// **'Error while collecting Sentinel rewards'**
  String get errorCollectingSentinelRewards;

  /// No description provided for @errorCollectingStakingRewards.
  ///
  /// In en, this message translates to:
  /// **'Error while collecting staking rewards'**
  String get errorCollectingStakingRewards;

  /// No description provided for @errorCompletingSwap.
  ///
  /// In en, this message translates to:
  /// **'Error while completing swap'**
  String get errorCompletingSwap;

  /// No description provided for @errorConfirmingAutoEraseLimit.
  ///
  /// In en, this message translates to:
  /// **'Error while confirming auto-erase limit'**
  String get errorConfirmingAutoEraseLimit;

  /// No description provided for @errorConfirmingAutoLockInterval.
  ///
  /// In en, this message translates to:
  /// **'Error while confirming auto-lock interval'**
  String get errorConfirmingAutoLockInterval;

  /// No description provided for @errorCreatingPhase.
  ///
  /// In en, this message translates to:
  /// **'Error while creating phase'**
  String get errorCreatingPhase;

  /// No description provided for @errorCreatingToken.
  ///
  /// In en, this message translates to:
  /// **'Error while creating a new ZTS token'**
  String get errorCreatingToken;

  /// No description provided for @errorDecryptingWallet.
  ///
  /// In en, this message translates to:
  /// **'An error occurred while trying to decrypt wallet'**
  String get errorDecryptingWallet;

  /// No description provided for @errorDeletingNodeFromDatabase.
  ///
  /// In en, this message translates to:
  /// **'Error during deleting node {node} from the database'**
  String errorDeletingNodeFromDatabase(String node);

  /// No description provided for @errorDeletingNotification.
  ///
  /// In en, this message translates to:
  /// **'Error while deleting notification'**
  String get errorDeletingNotification;

  /// No description provided for @errorDeletingSwap.
  ///
  /// In en, this message translates to:
  /// **'Error while deleting swap'**
  String get errorDeletingSwap;

  /// No description provided for @errorDeployingPillar.
  ///
  /// In en, this message translates to:
  /// **'Error while deploying a Pillar'**
  String get errorDeployingPillar;

  /// No description provided for @errorDeployingSentinel.
  ///
  /// In en, this message translates to:
  /// **'Error while deploying the Sentinel Node'**
  String get errorDeployingSentinel;

  /// No description provided for @errorDisassemblingPillar.
  ///
  /// In en, this message translates to:
  /// **'Error while disassembling Pillar'**
  String get errorDisassemblingPillar;

  /// No description provided for @errorDisassemblingSentinel.
  ///
  /// In en, this message translates to:
  /// **'Error while disassembling Sentinel'**
  String get errorDisassemblingSentinel;

  /// No description provided for @errorExportingSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Error while exporting Seed Vault'**
  String get errorExportingSeedVault;

  /// No description provided for @errorGeneratingPlasma.
  ///
  /// In en, this message translates to:
  /// **'Error while generating Plasma'**
  String get errorGeneratingPlasma;

  /// No description provided for @errorGettingVoteBreakdown.
  ///
  /// In en, this message translates to:
  /// **'Error while trying to get the vote breakdown'**
  String get errorGettingVoteBreakdown;

  /// No description provided for @errorJoiningSwap.
  ///
  /// In en, this message translates to:
  /// **'Error while joining swap'**
  String get errorJoiningSwap;

  /// No description provided for @errorMintingToken.
  ///
  /// In en, this message translates to:
  /// **'Error while trying to mint {symbol}'**
  String errorMintingToken(Object symbol);

  /// No description provided for @errorReclaimingDeposit.
  ///
  /// In en, this message translates to:
  /// **'Error while reclaiming deposit'**
  String get errorReclaimingDeposit;

  /// No description provided for @errorRemovingTokenFromFavorites.
  ///
  /// In en, this message translates to:
  /// **'Error removing {name} token from favorites'**
  String errorRemovingTokenFromFavorites(Object name);

  /// No description provided for @errorRemovingWalletFile.
  ///
  /// In en, this message translates to:
  /// **'Error removing wallet file'**
  String get errorRemovingWalletFile;

  /// No description provided for @errorRestartingEmbeddedNode.
  ///
  /// In en, this message translates to:
  /// **'Error restarting embedded node'**
  String get errorRestartingEmbeddedNode;

  /// No description provided for @errorSavingChainConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Error saving chain configuration'**
  String get errorSavingChainConfiguration;

  /// No description provided for @errorSettingAutoReceivePreference.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while setting automatic receive preference'**
  String get errorSettingAutoReceivePreference;

  /// No description provided for @errorSettingClientChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Error while setting the new client chain identifier'**
  String get errorSettingClientChainIdentifier;

  /// No description provided for @errorSettingDesktopNotifications.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while setting desktop notifications preference'**
  String get errorSettingDesktopNotifications;

  /// No description provided for @errorSettingLaunchAtStartup.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while setting launch at startup preference'**
  String get errorSettingLaunchAtStartup;

  /// No description provided for @errorSigningMessage.
  ///
  /// In en, this message translates to:
  /// **'Error while signing message'**
  String get errorSigningMessage;

  /// No description provided for @errorStartingSwap.
  ///
  /// In en, this message translates to:
  /// **'Error while starting swap'**
  String get errorStartingSwap;

  /// No description provided for @errorSubmittingDonation.
  ///
  /// In en, this message translates to:
  /// **'Error while submitting donation'**
  String get errorSubmittingDonation;

  /// No description provided for @errorSubmittingProject.
  ///
  /// In en, this message translates to:
  /// **'Error while submitting project'**
  String get errorSubmittingProject;

  /// No description provided for @errorTransferringTokenOwnership.
  ///
  /// In en, this message translates to:
  /// **'Error while trying to transfer token ownership'**
  String get errorTransferringTokenOwnership;

  /// No description provided for @errorUndelegating.
  ///
  /// In en, this message translates to:
  /// **'Error while undelegating'**
  String get errorUndelegating;

  /// No description provided for @errorUpdatingPhase.
  ///
  /// In en, this message translates to:
  /// **'Error while updating phase'**
  String get errorUpdatingPhase;

  /// No description provided for @errorUpdatingPillar.
  ///
  /// In en, this message translates to:
  /// **'Error while updating Pillar'**
  String get errorUpdatingPillar;

  /// No description provided for @errorUpdatingTokenFlags.
  ///
  /// In en, this message translates to:
  /// **'Error updating token flags'**
  String get errorUpdatingTokenFlags;

  /// No description provided for @errorVerifyingFileHash.
  ///
  /// In en, this message translates to:
  /// **'Error while verifying file hash'**
  String get errorVerifyingFileHash;

  /// No description provided for @errorVerifyingMessage.
  ///
  /// In en, this message translates to:
  /// **'Error while verifying message'**
  String get errorVerifyingMessage;

  /// No description provided for @errorVotingProject.
  ///
  /// In en, this message translates to:
  /// **'Error while voting project'**
  String get errorVotingProject;

  /// No description provided for @errorWhileCancellingPlasma.
  ///
  /// In en, this message translates to:
  /// **'Error while cancelling Plasma'**
  String get errorWhileCancellingPlasma;

  /// No description provided for @errorWhileCancellingStake.
  ///
  /// In en, this message translates to:
  /// **'Error while cancelling stake'**
  String get errorWhileCancellingStake;

  /// No description provided for @errorWhileDeactivatingPairing.
  ///
  /// In en, this message translates to:
  /// **'Error while deactivating pairing'**
  String get errorWhileDeactivatingPairing;

  /// No description provided for @errorWhileDepositing.
  ///
  /// In en, this message translates to:
  /// **'Error while depositing {kQsrCoinSymbol}'**
  String errorWhileDepositing(Object kQsrCoinSymbol);

  /// No description provided for @errorWhileDisconnectingSession.
  ///
  /// In en, this message translates to:
  /// **'Error while disconnecting session'**
  String get errorWhileDisconnectingSession;

  /// No description provided for @errorWhileGeneratingNewAddress.
  ///
  /// In en, this message translates to:
  /// **'Error while generating new address'**
  String get errorWhileGeneratingNewAddress;

  /// No description provided for @errorWhileGeneratingStake.
  ///
  /// In en, this message translates to:
  /// **'Error while generating stake'**
  String get errorWhileGeneratingStake;

  /// No description provided for @errorWhileWithdrawing.
  ///
  /// In en, this message translates to:
  /// **'Error while withdrawing {kQsrCoinSymbol}'**
  String errorWhileWithdrawing(Object kQsrCoinSymbol);

  /// No description provided for @errorWipingChainData.
  ///
  /// In en, this message translates to:
  /// **'Error wiping chain data'**
  String get errorWipingChainData;

  /// Displays a generic error prefix followed by the error message.
  ///
  /// In en, this message translates to:
  /// **'Error: {message}'**
  String errorWithMessage(String message);

  /// No description provided for @estimate.
  ///
  /// In en, this message translates to:
  /// **'Estimate'**
  String get estimate;

  /// No description provided for @exchangeRate.
  ///
  /// In en, this message translates to:
  /// **'Exchange Rate'**
  String get exchangeRate;

  /// No description provided for @expectedProducedMomentums.
  ///
  /// In en, this message translates to:
  /// **'Expected/produced momentums'**
  String get expectedProducedMomentums;

  /// No description provided for @experimentalSwapWarning.
  ///
  /// In en, this message translates to:
  /// **'Experimental. Funds can be lost; split a large swap. The wallet does not auto-lock during a swap.'**
  String get experimentalSwapWarning;

  /// No description provided for @expiration.
  ///
  /// In en, this message translates to:
  /// **'Expiration'**
  String get expiration;

  /// No description provided for @expired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get expired;

  /// No description provided for @expires.
  ///
  /// In en, this message translates to:
  /// **'Expires'**
  String get expires;

  /// No description provided for @expiresIn.
  ///
  /// In en, this message translates to:
  /// **'Expires in'**
  String get expiresIn;

  /// No description provided for @explorer.
  ///
  /// In en, this message translates to:
  /// **'Explorer'**
  String get explorer;

  /// No description provided for @explorers.
  ///
  /// In en, this message translates to:
  /// **'Explorers'**
  String get explorers;

  /// No description provided for @export.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// No description provided for @exportEncryptedSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Export Encrypted Seed Vault'**
  String get exportEncryptedSeedVault;

  /// No description provided for @exportSeed.
  ///
  /// In en, this message translates to:
  /// **'Export Seed'**
  String get exportSeed;

  /// No description provided for @exportSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Export Seed Vault'**
  String get exportSeedVault;

  /// No description provided for @failedToCancelFusesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Failed to cancel 1 fuse.} other{Failed to cancel {count} fuses.}}'**
  String failedToCancelFusesCount(int count);

  /// Error dialog body shown when clearing local wallet or cache data fails and offers a retry.
  ///
  /// In en, this message translates to:
  /// **'Failed to clear local wallet data:\n{error}\n\nWould you like to retry?'**
  String failedToClearLocalWalletData(String error);

  /// No description provided for @failedToCompleteSwap.
  ///
  /// In en, this message translates to:
  /// **'Failed to complete swap'**
  String get failedToCompleteSwap;

  /// No description provided for @failedToCompleteSwapWithError.
  ///
  /// In en, this message translates to:
  /// **'Failed to complete the swap: {error}'**
  String failedToCompleteSwapWithError(String error);

  /// No description provided for @failedToReceiveTransaction.
  ///
  /// In en, this message translates to:
  /// **'Failed to receive the transaction: {error}'**
  String failedToReceiveTransaction(String error);

  /// No description provided for @favorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get favorites;

  /// No description provided for @fee.
  ///
  /// In en, this message translates to:
  /// **'Fee'**
  String get fee;

  /// No description provided for @fieldMustNotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'{fieldName} must not be empty'**
  String fieldMustNotBeEmpty(String fieldName);

  /// No description provided for @file.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get file;

  /// No description provided for @fileHashVerifiedSuccessfully.
  ///
  /// In en, this message translates to:
  /// **'File hash verified successfully'**
  String get fileHashVerifiedSuccessfully;

  /// No description provided for @fileHashVerifiedWithSignedHash.
  ///
  /// In en, this message translates to:
  /// **'File hash was successfully verified with the signed hash: {signedHash}'**
  String fileHashVerifiedWithSignedHash(String signedHash);

  /// No description provided for @firstTimeSendingToAddress.
  ///
  /// In en, this message translates to:
  /// **'First time sending to this address.'**
  String get firstTimeSendingToAddress;

  /// No description provided for @flags.
  ///
  /// In en, this message translates to:
  /// **'Flags'**
  String get flags;

  /// No description provided for @followNodeChain.
  ///
  /// In en, this message translates to:
  /// **'Follow node ({chainId})'**
  String followNodeChain(int chainId);

  /// No description provided for @followsTheNode.
  ///
  /// In en, this message translates to:
  /// **'{chainId} · follows the node'**
  String followsTheNode(int chainId);

  /// No description provided for @forText.
  ///
  /// In en, this message translates to:
  /// **'For'**
  String get forText;

  /// No description provided for @forgotPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot the password'**
  String get forgotPassword;

  /// No description provided for @forgotThePassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot the password'**
  String get forgotThePassword;

  /// No description provided for @from.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get from;

  /// No description provided for @fromAddressToAddress.
  ///
  /// In en, this message translates to:
  /// **'From {from} to {to}'**
  String fromAddressToAddress(String from, String to);

  /// No description provided for @fromFusedQsrNoWait.
  ///
  /// In en, this message translates to:
  /// **'From fused QSR, no wait'**
  String get fromFusedQsrNoWait;

  /// No description provided for @fuelForTheMothership.
  ///
  /// In en, this message translates to:
  /// **'Fuel for the Mothership'**
  String get fuelForTheMothership;

  /// No description provided for @fund.
  ///
  /// In en, this message translates to:
  /// **'Fund'**
  String get fund;

  /// No description provided for @fuse.
  ///
  /// In en, this message translates to:
  /// **'Fuse'**
  String get fuse;

  /// No description provided for @fusePlasmaDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about Plasma available per wallet address. A minimum of 10 {kQsrCoinSymbol} are needed to be fused in order to generate Plasma. The more {kQsrCoinSymbol} fused, the more Plasma is produced for the beneficiary address\n\nInsufficient Plasma: Proof-of-work for Plasma generation; limited to 1 transaction per momentum\nLow Plasma: between 10 and 89 {kQsrCoinSymbol}\nAverage Plasma: between 90 and 119 {kQsrCoinSymbol}\nHigh Plasma: over 120 {kQsrCoinSymbol}; recommended for complex transactions (register Pillars, Sentinels, staking and issuing ZTS tokens)'**
  String fusePlasmaDescription(Object kQsrCoinSymbol);

  /// No description provided for @fusePlasmaTitle.
  ///
  /// In en, this message translates to:
  /// **'Fuse Plasma'**
  String get fusePlasmaTitle;

  /// No description provided for @fused.
  ///
  /// In en, this message translates to:
  /// **'Fused'**
  String get fused;

  /// No description provided for @fusedByYou.
  ///
  /// In en, this message translates to:
  /// **'Fused by you'**
  String get fusedByYou;

  /// No description provided for @fusedPlasmaDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays all your addresses that have Plasma generated by fusing {kQsrCoinSymbol}'**
  String fusedPlasmaDescription(Object kQsrCoinSymbol);

  /// No description provided for @fusedPlasmaTitle.
  ///
  /// In en, this message translates to:
  /// **'Fused Plasma'**
  String get fusedPlasmaTitle;

  /// No description provided for @general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get general;

  /// No description provided for @generatingPlasma.
  ///
  /// In en, this message translates to:
  /// **'Generating Plasma'**
  String get generatingPlasma;

  /// No description provided for @genericWalletAndNetworkInfo.
  ///
  /// In en, this message translates to:
  /// **'Generic wallet & network information'**
  String get genericWalletAndNetworkInfo;

  /// No description provided for @genesis.
  ///
  /// In en, this message translates to:
  /// **'Genesis'**
  String get genesis;

  /// No description provided for @genesisFileChainIdMismatch.
  ///
  /// In en, this message translates to:
  /// **'Genesis file chainIdentifier ({actualChainId}) does not match Chain {expectedChainId}: {path}'**
  String genesisFileChainIdMismatch(
    int actualChainId,
    int expectedChainId,
    String path,
  );

  /// No description provided for @genesisFileExceedsMaxSize.
  ///
  /// In en, this message translates to:
  /// **'Genesis file exceeds maximum size of {maxMb} MB: {path}'**
  String genesisFileExceedsMaxSize(int maxMb, String path);

  /// No description provided for @genesisFileFailedValidation.
  ///
  /// In en, this message translates to:
  /// **'Genesis file failed validation ({reason}): {path}'**
  String genesisFileFailedValidation(String reason, String path);

  /// No description provided for @genesisFileInsideSyncDirectory.
  ///
  /// In en, this message translates to:
  /// **'Genesis file cannot be placed inside a wiped sync directory (nom, consensus, network, log): {path}'**
  String genesisFileInsideSyncDirectory(String path);

  /// No description provided for @genesisFileInvalidJson.
  ///
  /// In en, this message translates to:
  /// **'Genesis file must be a valid JSON object: {path}'**
  String genesisFileInvalidJson(String path);

  /// No description provided for @genesisFileMissingChainId.
  ///
  /// In en, this message translates to:
  /// **'Genesis file is missing an integer chainIdentifier: {path}'**
  String genesisFileMissingChainId(String path);

  /// No description provided for @genesisFileNotFound.
  ///
  /// In en, this message translates to:
  /// **'Genesis file not found: {path}'**
  String genesisFileNotFound(String path);

  /// No description provided for @genesisFileNotRegularFile.
  ///
  /// In en, this message translates to:
  /// **'Genesis path must be a regular file (symlinks and directories are not allowed): {path}'**
  String genesisFileNotRegularFile(String path);

  /// No description provided for @genesisFilePath.
  ///
  /// In en, this message translates to:
  /// **'Genesis file path'**
  String get genesisFilePath;

  /// No description provided for @genesisFileRequiredForChain.
  ///
  /// In en, this message translates to:
  /// **'A genesis.json file is required to run the embedded node on Chain {chainId}. Configure one in Settings or place it at {path}.'**
  String genesisFileRequiredForChain(int chainId, String path);

  /// No description provided for @getStartedInSecondsBackUpAnytime.
  ///
  /// In en, this message translates to:
  /// **'Get started in seconds · Back up anytime'**
  String get getStartedInSecondsBackUpAnytime;

  /// No description provided for @globeAnimation.
  ///
  /// In en, this message translates to:
  /// **'Globe'**
  String get globeAnimation;

  /// No description provided for @goBack.
  ///
  /// In en, this message translates to:
  /// **'Go back'**
  String get goBack;

  /// No description provided for @hardwareWallet.
  ///
  /// In en, this message translates to:
  /// **'Hardware wallet'**
  String get hardwareWallet;

  /// No description provided for @hardwareWalletsNotSupportedOnMobile.
  ///
  /// In en, this message translates to:
  /// **'Hardware wallets are not yet supported on mobile'**
  String get hardwareWalletsNotSupportedOnMobile;

  /// No description provided for @hash.
  ///
  /// In en, this message translates to:
  /// **'Hash'**
  String get hash;

  /// No description provided for @hashOrPublicKeyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Hash or public key invalid'**
  String get hashOrPublicKeyInvalid;

  /// No description provided for @hashValue.
  ///
  /// In en, this message translates to:
  /// **'Hash: {value}'**
  String hashValue(Object value);

  /// No description provided for @hashlock.
  ///
  /// In en, this message translates to:
  /// **'Hashlock'**
  String get hashlock;

  /// No description provided for @hashlockNotUnique.
  ///
  /// In en, this message translates to:
  /// **'The hashlock is not unique.'**
  String get hashlockNotUnique;

  /// No description provided for @have.
  ///
  /// In en, this message translates to:
  /// **'Have'**
  String get have;

  /// No description provided for @held.
  ///
  /// In en, this message translates to:
  /// **'Held'**
  String get held;

  /// No description provided for @hideBalances.
  ///
  /// In en, this message translates to:
  /// **'Hide balances'**
  String get hideBalances;

  /// No description provided for @hideDetails.
  ///
  /// In en, this message translates to:
  /// **'Hide details'**
  String get hideDetails;

  /// No description provided for @hideQr.
  ///
  /// In en, this message translates to:
  /// **'Hide QR'**
  String get hideQr;

  /// No description provided for @highCaps.
  ///
  /// In en, this message translates to:
  /// **'HIGH'**
  String get highCaps;

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// No description provided for @hoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} h ago'**
  String hoursAgo(int count);

  /// No description provided for @hoursCount.
  ///
  /// In en, this message translates to:
  /// **'{count} h'**
  String hoursCount(int count);

  /// No description provided for @howItWorks.
  ///
  /// In en, this message translates to:
  /// **'How it works'**
  String get howItWorks;

  /// No description provided for @htlcCheckpointResetFailedAfterWipe.
  ///
  /// In en, this message translates to:
  /// **'Chain {chainId} sync data was wiped, but resetting the HTLC scan checkpoint failed. The embedded node was kept stopped — retry Wipe before syncing so rebuilt HTLC blocks are not skipped.'**
  String htlcCheckpointResetFailedAfterWipe(int chainId);

  /// No description provided for @htlcFundingLocksOnlySentAmount.
  ///
  /// In en, this message translates to:
  /// **'Funding only locks your sent amount in an HTLC. It does not enforce what the counterparty deposits — verify their HTLC before completing the swap.'**
  String get htlcFundingLocksOnlySentAmount;

  /// No description provided for @huge.
  ///
  /// In en, this message translates to:
  /// **'Huge'**
  String get huge;

  /// No description provided for @icons.
  ///
  /// In en, this message translates to:
  /// **'Icons'**
  String get icons;

  /// No description provided for @iconsOnlyLabelsOnHover.
  ///
  /// In en, this message translates to:
  /// **'Icons only, labels on hover'**
  String get iconsOnlyLabelsOnHover;

  /// No description provided for @idWithValue.
  ///
  /// In en, this message translates to:
  /// **'ID {id}'**
  String idWithValue(String id);

  /// No description provided for @idle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get idle;

  /// No description provided for @iHaveWrittenItDown.
  ///
  /// In en, this message translates to:
  /// **'I\'ve Written It Down'**
  String get iHaveWrittenItDown;

  /// No description provided for @importWallet.
  ///
  /// In en, this message translates to:
  /// **'Import wallet'**
  String get importWallet;

  /// No description provided for @importYourWallet.
  ///
  /// In en, this message translates to:
  /// **'Import your wallet'**
  String get importYourWallet;

  /// No description provided for @importingSeed.
  ///
  /// In en, this message translates to:
  /// **'Importing seed'**
  String get importingSeed;

  /// No description provided for @inDaysAndHours.
  ///
  /// In en, this message translates to:
  /// **'in {days} d {hours} h'**
  String inDaysAndHours(int days, int hours);

  /// No description provided for @inEntriesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{in 1 entry} other{in {count} entries}}'**
  String inEntriesCount(int count);

  /// No description provided for @inHours.
  ///
  /// In en, this message translates to:
  /// **'in {hours} h'**
  String inHours(int hours);

  /// No description provided for @incomingAmount.
  ///
  /// In en, this message translates to:
  /// **'Incoming {amount} {symbol}'**
  String incomingAmount(String amount, String symbol);

  /// No description provided for @incomingFundsAndZapsInTray.
  ///
  /// In en, this message translates to:
  /// **'Incoming funds and zaps when the window is in the tray'**
  String get incomingFundsAndZapsInTray;

  /// No description provided for @incorrectPassword.
  ///
  /// In en, this message translates to:
  /// **'Incorrect password'**
  String get incorrectPassword;

  /// No description provided for @incorrectPasswordTriesLeftRemoved.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Incorrect password. 1 try left, then this wallet is removed from this computer.} other{Incorrect password. {count} tries left, then this wallet is removed from this computer.}}'**
  String incorrectPasswordTriesLeftRemoved(int count);

  /// No description provided for @initializingWalletPleaseWait.
  ///
  /// In en, this message translates to:
  /// **'Initializing wallet, please wait'**
  String get initializingWalletPleaseWait;

  /// No description provided for @innovateInspireBuild.
  ///
  /// In en, this message translates to:
  /// **'Innovate. Inspire. Build.'**
  String get innovateInspireBuild;

  /// No description provided for @inputAmountToSend.
  ///
  /// In en, this message translates to:
  /// **'Input an amount to send'**
  String get inputAmountToSend;

  /// No description provided for @inputDepositId.
  ///
  /// In en, this message translates to:
  /// **'Input the deposit ID'**
  String get inputDepositId;

  /// No description provided for @inputNotValidNumber.
  ///
  /// In en, this message translates to:
  /// **'Input is not a valid number'**
  String get inputNotValidNumber;

  /// No description provided for @inputSeedOrImportSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Input your seed or import the Seed Vault'**
  String get inputSeedOrImportSeedVault;

  /// No description provided for @inputSeedVaultKeyToContinue.
  ///
  /// In en, this message translates to:
  /// **'Input the Seed Vault Key to continue'**
  String get inputSeedVaultKeyToContinue;

  /// No description provided for @inputtedNumberHasTooManyDecimals.
  ///
  /// In en, this message translates to:
  /// **'Inputted number has too many decimals'**
  String get inputtedNumberHasTooManyDecimals;

  /// No description provided for @installFromFile.
  ///
  /// In en, this message translates to:
  /// **'Install from file'**
  String get installFromFile;

  /// No description provided for @installRestartNode.
  ///
  /// In en, this message translates to:
  /// **'Install, restart node'**
  String get installRestartNode;

  /// No description provided for @integratedFullNodeEnhancedSecurity.
  ///
  /// In en, this message translates to:
  /// **'Integrated Full Node: enhanced security and privacy'**
  String get integratedFullNodeEnhancedSecurity;

  /// No description provided for @invalidAddress.
  ///
  /// In en, this message translates to:
  /// **'Invalid address'**
  String get invalidAddress;

  /// No description provided for @invalidAmount.
  ///
  /// In en, this message translates to:
  /// **'Invalid amount'**
  String get invalidAmount;

  /// No description provided for @invalidHash.
  ///
  /// In en, this message translates to:
  /// **'Invalid hash'**
  String get invalidHash;

  /// No description provided for @invalidNode.
  ///
  /// In en, this message translates to:
  /// **'Invalid Node'**
  String get invalidNode;

  /// No description provided for @invalidPassword.
  ///
  /// In en, this message translates to:
  /// **'Invalid password'**
  String get invalidPassword;

  /// No description provided for @invalidQrCode.
  ///
  /// In en, this message translates to:
  /// **'Invalid QR code'**
  String get invalidQrCode;

  /// No description provided for @invalidQrCodeException.
  ///
  /// In en, this message translates to:
  /// **'Invalid QR code exception'**
  String get invalidQrCodeException;

  /// No description provided for @invalidSecret.
  ///
  /// In en, this message translates to:
  /// **'Invalid secret'**
  String get invalidSecret;

  /// No description provided for @invalidSeederUrl.
  ///
  /// In en, this message translates to:
  /// **'Invalid P2P seeder URL (expected enode://<128-char hex>@<ip>:<port>): {seeder}'**
  String invalidSeederUrl(String seeder);

  /// No description provided for @invalidSwap.
  ///
  /// In en, this message translates to:
  /// **'Invalid swap'**
  String get invalidSwap;

  /// No description provided for @invalidSwapSecret.
  ///
  /// In en, this message translates to:
  /// **'Invalid swap secret.'**
  String get invalidSwapSecret;

  /// No description provided for @invalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Invalid URL'**
  String get invalidUrl;

  /// No description provided for @ip.
  ///
  /// In en, this message translates to:
  /// **'IP'**
  String get ip;

  /// No description provided for @issue.
  ///
  /// In en, this message translates to:
  /// **'Issue'**
  String get issue;

  /// No description provided for @issueFee.
  ///
  /// In en, this message translates to:
  /// **'Issue fee'**
  String get issueFee;

  /// No description provided for @issueToken.
  ///
  /// In en, this message translates to:
  /// **'Issue Token'**
  String get issueToken;

  /// No description provided for @issuedByYou.
  ///
  /// In en, this message translates to:
  /// **'Issued by you'**
  String get issuedByYou;

  /// No description provided for @joinSwap.
  ///
  /// In en, this message translates to:
  /// **'Join swap'**
  String get joinSwap;

  /// No description provided for @joinTheAliensBuildingNom.
  ///
  /// In en, this message translates to:
  /// **'Join the Aliens building the future on Network of Momentum'**
  String get joinTheAliensBuildingNom;

  /// No description provided for @joinsProducersWithinAFewMomentums.
  ///
  /// In en, this message translates to:
  /// **'It joins the producers within a few momentums.'**
  String get joinsProducersWithinAFewMomentums;

  /// No description provided for @keepLedgerUnlockedZenonAppOpen.
  ///
  /// In en, this message translates to:
  /// **'Keep your Ledger unlocked with the Zenon app open.'**
  String get keepLedgerUnlockedZenonAppOpen;

  /// No description provided for @keptOnThisComputerUntilTheyJoin.
  ///
  /// In en, this message translates to:
  /// **'Kept on this computer until they join'**
  String get keptOnThisComputerUntilTheyJoin;

  /// No description provided for @keystoreDoesNotContainRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'This keystore file does not contain a recovery phrase.'**
  String get keystoreDoesNotContainRecoveryPhrase;

  /// No description provided for @labelAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'Label already exists'**
  String get labelAlreadyExists;

  /// No description provided for @labelAlreadyExistsInDatabase.
  ///
  /// In en, this message translates to:
  /// **'Label {label} already exists in the database'**
  String labelAlreadyExistsInDatabase(String label);

  /// No description provided for @labelCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Label can\'t be empty'**
  String get labelCannotBeEmpty;

  /// No description provided for @labelExceedsMaxLength.
  ///
  /// In en, this message translates to:
  /// **'The label {label} is {length} characters long, which is more than the {maxLength} limit.'**
  String labelExceedsMaxLength(String label, int length, int maxLength);

  /// No description provided for @labelHasTooManyCharacters.
  ///
  /// In en, this message translates to:
  /// **'The label has more than {maxLength} characters'**
  String labelHasTooManyCharacters(int maxLength);

  /// No description provided for @labels.
  ///
  /// In en, this message translates to:
  /// **'Labels'**
  String get labels;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @large.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get large;

  /// No description provided for @lastAttemptWalletWillReset.
  ///
  /// In en, this message translates to:
  /// **'Last attempt. The wallet will be reset if this attempt fails'**
  String get lastAttemptWalletWillReset;

  /// No description provided for @lastSentAgo.
  ///
  /// In en, this message translates to:
  /// **'Last sent {when} ago.'**
  String lastSentAgo(String when);

  /// No description provided for @lastSevenDays.
  ///
  /// In en, this message translates to:
  /// **'Last 7 days'**
  String get lastSevenDays;

  /// No description provided for @laterTwentyFourHours.
  ///
  /// In en, this message translates to:
  /// **'Later (24h)'**
  String get laterTwentyFourHours;

  /// No description provided for @latestTransactionsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the latest transactions (including ZTS tokens) of your selected address'**
  String get latestTransactionsDescription;

  /// No description provided for @latestTransactionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Latest Transactions'**
  String get latestTransactionsTitle;

  /// No description provided for @latestTransactionsTransferDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the latest transactions (including ZTS tokens) involving your wallet addresses'**
  String get latestTransactionsTransferDescription;

  /// No description provided for @launchAnimation.
  ///
  /// In en, this message translates to:
  /// **'Launch'**
  String get launchAnimation;

  /// No description provided for @launchAtStartup.
  ///
  /// In en, this message translates to:
  /// **'Launch at startup'**
  String get launchAtStartup;

  /// No description provided for @launchAtStartupPreferenceStatus.
  ///
  /// In en, this message translates to:
  /// **'Launch at startup preference was {status}'**
  String launchAtStartupPreferenceStatus(String status);

  /// No description provided for @launchAtStartupStatus.
  ///
  /// In en, this message translates to:
  /// **'Launch startup {status}'**
  String launchAtStartupStatus(String status);

  /// Displays a Ledger error prefix followed by the error details.
  ///
  /// In en, this message translates to:
  /// **'Ledger: {details}'**
  String ledgerWithDetails(String details);

  /// Displays a Ledger hardware device label with its name.
  ///
  /// In en, this message translates to:
  /// **'Ledger {name}'**
  String ledgerWithName(String name);

  /// No description provided for @ledgerWithZenonAppOpen.
  ///
  /// In en, this message translates to:
  /// **'Ledger, with the Zenon app open'**
  String get ledgerWithZenonAppOpen;

  /// No description provided for @leftUnderMaxSupply.
  ///
  /// In en, this message translates to:
  /// **'{amount} left under the max supply.'**
  String leftUnderMaxSupply(Object amount);

  /// No description provided for @lettersNumbersThreeToForty.
  ///
  /// In en, this message translates to:
  /// **'Letters, numbers, 3 to 40.'**
  String get lettersNumbersThreeToForty;

  /// No description provided for @lettersNumbersThreeToFortyFree.
  ///
  /// In en, this message translates to:
  /// **'Letters, numbers, 3 to 40. Free.'**
  String get lettersNumbersThreeToFortyFree;

  /// No description provided for @level.
  ///
  /// In en, this message translates to:
  /// **'Level'**
  String get level;

  /// No description provided for @licences.
  ///
  /// In en, this message translates to:
  /// **'Licences'**
  String get licences;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @linkToProjectArticle.
  ///
  /// In en, this message translates to:
  /// **'Link to project article'**
  String get linkToProjectArticle;

  /// No description provided for @links.
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get links;

  /// No description provided for @linksFollowChainNoneOffChainOne.
  ///
  /// In en, this message translates to:
  /// **'Links follow the chain. None off chain 1.'**
  String get linksFollowChainNoneOffChainOne;

  /// No description provided for @listContainsAllProjects.
  ///
  /// In en, this message translates to:
  /// **'This card displays a list that contains all the projects'**
  String get listContainsAllProjects;

  /// No description provided for @listensClipboardForWalletConnectUri.
  ///
  /// In en, this message translates to:
  /// **'Listens to the values passed to the clipboard and sends a notification when a WalletConnect URI has been copied'**
  String get listensClipboardForWalletConnectUri;

  /// No description provided for @localNodePortAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'Cannot start the bundled embedded node because another process is already listening on {url}. Stop the external node and try again.'**
  String localNodePortAlreadyInUse(String url);

  /// No description provided for @localNodeReportedUnexpectedChain.
  ///
  /// In en, this message translates to:
  /// **'Local node reported Chain {actualChainId} instead of expected Chain {expectedChainId}. Another node may already be running on this port.'**
  String localNodeReportedUnexpectedChain(
    int actualChainId,
    int expectedChainId,
  );

  /// No description provided for @localTimeDiscrepancyDetected.
  ///
  /// In en, this message translates to:
  /// **'Local time discrepancy detected. Please confirm your operating system\'s time is correct before conducting P2P swaps.'**
  String get localTimeDiscrepancyDetected;

  /// No description provided for @locale.
  ///
  /// In en, this message translates to:
  /// **'Locale'**
  String get locale;

  /// No description provided for @lock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lock;

  /// No description provided for @lockAfter.
  ///
  /// In en, this message translates to:
  /// **'Lock after'**
  String get lockAfter;

  /// No description provided for @lockAfterMinutesOfInactivity.
  ///
  /// In en, this message translates to:
  /// **'Lock after {minutes} minutes of inactivity'**
  String lockAfterMinutesOfInactivity(int minutes);

  /// No description provided for @lockLowercase.
  ///
  /// In en, this message translates to:
  /// **'lock'**
  String get lockLowercase;

  /// No description provided for @locked.
  ///
  /// In en, this message translates to:
  /// **'{kQsrCoinSymbol} locked'**
  String locked(Object kQsrCoinSymbol);

  /// No description provided for @lockedText.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get lockedText;

  /// No description provided for @locks.
  ///
  /// In en, this message translates to:
  /// **'Locks'**
  String get locks;

  /// No description provided for @looksLikeContactButIsNot.
  ///
  /// In en, this message translates to:
  /// **'Looks like {name}, but is not'**
  String looksLikeContactButIsNot(Object name);

  /// No description provided for @lowCaps.
  ///
  /// In en, this message translates to:
  /// **'LOW'**
  String get lowCaps;

  /// No description provided for @main.
  ///
  /// In en, this message translates to:
  /// **'Main'**
  String get main;

  /// No description provided for @mainOptional.
  ///
  /// In en, this message translates to:
  /// **'Main (optional)'**
  String get mainOptional;

  /// No description provided for @mainWallet.
  ///
  /// In en, this message translates to:
  /// **'Main'**
  String get mainWallet;

  /// No description provided for @makeAnotherDonation.
  ///
  /// In en, this message translates to:
  /// **'Make another donation'**
  String get makeAnotherDonation;

  /// No description provided for @manageReceivingFunds.
  ///
  /// In en, this message translates to:
  /// **'Manage receiving funds'**
  String get manageReceivingFunds;

  /// No description provided for @manageSendingFunds.
  ///
  /// In en, this message translates to:
  /// **'Manage sending funds'**
  String get manageSendingFunds;

  /// No description provided for @management.
  ///
  /// In en, this message translates to:
  /// **'{kQsrCoinSymbol} management'**
  String management(Object kQsrCoinSymbol);

  /// No description provided for @mapAnimation.
  ///
  /// In en, this message translates to:
  /// **'Map'**
  String get mapAnimation;

  /// No description provided for @max.
  ///
  /// In en, this message translates to:
  /// **'Max'**
  String get max;

  /// No description provided for @maxSupply.
  ///
  /// In en, this message translates to:
  /// **'Max supply'**
  String get maxSupply;

  /// No description provided for @maxSupplyZeroForNonMintableTokens.
  ///
  /// In en, this message translates to:
  /// **'Max supply must be 0 for non-mintable tokens'**
  String get maxSupplyZeroForNonMintableTokens;

  /// No description provided for @menu.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get menu;

  /// No description provided for @message.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get message;

  /// No description provided for @messageOrSignatureInvalid.
  ///
  /// In en, this message translates to:
  /// **'Message or signature invalid'**
  String get messageOrSignatureInvalid;

  /// No description provided for @messageVerifiedSuccessfully.
  ///
  /// In en, this message translates to:
  /// **'Message verified successfully'**
  String get messageVerifiedSuccessfully;

  /// No description provided for @messageVerifiedWithSignature.
  ///
  /// In en, this message translates to:
  /// **'The message: {message} was successfully verified with the signature: {signature}'**
  String messageVerifiedWithSignature(String message, String signature);

  /// No description provided for @mine.
  ///
  /// In en, this message translates to:
  /// **'Mine'**
  String get mine;

  /// No description provided for @mint.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get mint;

  /// No description provided for @mintable.
  ///
  /// In en, this message translates to:
  /// **'Mintable'**
  String get mintable;

  /// No description provided for @mintableToken.
  ///
  /// In en, this message translates to:
  /// **'Mintable token'**
  String get mintableToken;

  /// No description provided for @mintingDisabledCannotBeReEnabled.
  ///
  /// In en, this message translates to:
  /// **'Minting is disabled and cannot be re-enabled.'**
  String get mintingDisabledCannotBeReEnabled;

  /// No description provided for @mintingDisabledForThisToken.
  ///
  /// In en, this message translates to:
  /// **'Minting is disabled for this token.'**
  String get mintingDisabledForThisToken;

  /// No description provided for @minutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} min ago'**
  String minutesAgo(int count);

  /// No description provided for @minutesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} min'**
  String minutesCount(int count);

  /// Explains how many minutes remain to join a swap.
  ///
  /// In en, this message translates to:
  /// **'You have <highlight>{minutes} minutes</highlight> left to join the swap.'**
  String minutesLeftToJoinSwap(int minutes);

  /// No description provided for @mnemonicIsNotValid.
  ///
  /// In en, this message translates to:
  /// **'Mnemonic is not valid'**
  String get mnemonicIsNotValid;

  /// No description provided for @modes.
  ///
  /// In en, this message translates to:
  /// **'Modes'**
  String get modes;

  /// No description provided for @momentum.
  ///
  /// In en, this message translates to:
  /// **'momentum'**
  String get momentum;

  /// No description provided for @momentumHash.
  ///
  /// In en, this message translates to:
  /// **'Momentum hash'**
  String get momentumHash;

  /// No description provided for @momentumHeight.
  ///
  /// In en, this message translates to:
  /// **'Momentum height'**
  String get momentumHeight;

  /// No description provided for @momentumPercentageGiven.
  ///
  /// In en, this message translates to:
  /// **'Momentum percentage given: {percentage}'**
  String momentumPercentageGiven(Object percentage);

  /// No description provided for @momentumReward.
  ///
  /// In en, this message translates to:
  /// **'Momentum reward'**
  String get momentumReward;

  /// No description provided for @momentums.
  ///
  /// In en, this message translates to:
  /// **'Momentums'**
  String get momentums;

  /// No description provided for @monthsAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} mo ago'**
  String monthsAgo(int count);

  /// No description provided for @monthsAndDaysCount.
  ///
  /// In en, this message translates to:
  /// **'{months} mo {days} d'**
  String monthsAndDaysCount(int months, int days);

  /// No description provided for @monthsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 month} other{{count} months}}'**
  String monthsCount(int count);

  /// No description provided for @morePlasmaRequired.
  ///
  /// In en, this message translates to:
  /// **'More Plasma is required to perform complex transactions. Please fuse enough QSR before proceeding.'**
  String get morePlasmaRequired;

  /// No description provided for @moreVotesNeededForQuorum.
  ///
  /// In en, this message translates to:
  /// **'{count} more votes needed to achieve quorum'**
  String moreVotesNeededForQuorum(int count);

  /// No description provided for @moreYesThanNoVotes.
  ///
  /// In en, this message translates to:
  /// **'More yes than no votes'**
  String get moreYesThanNoVotes;

  /// No description provided for @move.
  ///
  /// In en, this message translates to:
  /// **'move'**
  String get move;

  /// No description provided for @mustBeAddressFromWallet.
  ///
  /// In en, this message translates to:
  /// **'Must be an address from your wallet'**
  String get mustBeAddressFromWallet;

  /// No description provided for @myProjects.
  ///
  /// In en, this message translates to:
  /// **'My projects'**
  String get myProjects;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @nameAndAddresses.
  ///
  /// In en, this message translates to:
  /// **'Name and addresses'**
  String get nameAndAddresses;

  /// No description provided for @nameAndSymbol.
  ///
  /// In en, this message translates to:
  /// **'Name and symbol'**
  String get nameAndSymbol;

  /// No description provided for @nameIsRegistered.
  ///
  /// In en, this message translates to:
  /// **'{name} is registered'**
  String nameIsRegistered(String name);

  /// No description provided for @nameUpdated.
  ///
  /// In en, this message translates to:
  /// **'{name} updated'**
  String nameUpdated(String name);

  /// No description provided for @necessaryBudgetToCompletePhase.
  ///
  /// In en, this message translates to:
  /// **'Necessary budget to successfully complete this phase'**
  String get necessaryBudgetToCompletePhase;

  /// No description provided for @needYourPillar.
  ///
  /// In en, this message translates to:
  /// **'need your pillar'**
  String get needYourPillar;

  /// No description provided for @needsQuorumAndMoreYes.
  ///
  /// In en, this message translates to:
  /// **'Needs {quorum} votes and more yes than no.'**
  String needsQuorumAndMoreYes(Object quorum);

  /// No description provided for @needsSeedOrSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Needs the seed or a Seed Vault'**
  String get needsSeedOrSeedVault;

  /// No description provided for @needsVoting.
  ///
  /// In en, this message translates to:
  /// **'Needs voting'**
  String get needsVoting;

  /// No description provided for @needsYou.
  ///
  /// In en, this message translates to:
  /// **'Needs you'**
  String get needsYou;

  /// No description provided for @network.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get network;

  /// No description provided for @networkProtocolUpgradesOnChain.
  ///
  /// In en, this message translates to:
  /// **'Network protocol upgrades published on-chain.'**
  String get networkProtocolUpgradesOnChain;

  /// No description provided for @neverShareOrScreenshotRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Never share your words or take a screenshot.'**
  String get neverShareOrScreenshotRecoveryPhrase;

  /// No description provided for @newOwnerAddress.
  ///
  /// In en, this message translates to:
  /// **'New owner address'**
  String get newOwnerAddress;

  /// No description provided for @newPassword.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get newPassword;

  /// No description provided for @newSeedOfTwelveOrTwentyFourWords.
  ///
  /// In en, this message translates to:
  /// **'A new seed of 12 or 24 words'**
  String get newSeedOfTwelveOrTwentyFourWords;

  /// No description provided for @newest.
  ///
  /// In en, this message translates to:
  /// **'Newest'**
  String get newest;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @nice.
  ///
  /// In en, this message translates to:
  /// **'Nice'**
  String get nice;

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'no'**
  String get no;

  /// No description provided for @noAccountBlocksAvailable.
  ///
  /// In en, this message translates to:
  /// **'No account blocks available'**
  String get noAccountBlocksAvailable;

  /// No description provided for @noActivePairings.
  ///
  /// In en, this message translates to:
  /// **'No active pairings'**
  String get noActivePairings;

  /// No description provided for @noActiveProjects.
  ///
  /// In en, this message translates to:
  /// **'No active projects'**
  String get noActiveProjects;

  /// No description provided for @noActiveSessions.
  ///
  /// In en, this message translates to:
  /// **'No active sessions'**
  String get noActiveSessions;

  /// No description provided for @noActiveStakingEntries.
  ///
  /// In en, this message translates to:
  /// **'No active staking entries'**
  String get noActiveStakingEntries;

  /// No description provided for @noDelegationStatsAvailable.
  ///
  /// In en, this message translates to:
  /// **'No delegation stats available'**
  String get noDelegationStatsAvailable;

  /// No description provided for @nodeUrlMustUseWss.
  ///
  /// In en, this message translates to:
  /// **'Node URL must use wss://'**
  String get nodeUrlMustUseWss;

  /// No description provided for @noFusedPlasmaEntries.
  ///
  /// In en, this message translates to:
  /// **'No fused Plasma entries'**
  String get noFusedPlasmaEntries;

  /// No description provided for @noItemsFound.
  ///
  /// In en, this message translates to:
  /// **'No items founds'**
  String get noItemsFound;

  /// No description provided for @noMatchingPhases.
  ///
  /// In en, this message translates to:
  /// **'No matching phases found'**
  String get noMatchingPhases;

  /// No description provided for @noMoreItems.
  ///
  /// In en, this message translates to:
  /// **'No more items'**
  String get noMoreItems;

  /// No description provided for @noNotifications.
  ///
  /// In en, this message translates to:
  /// **'No notifications'**
  String get noNotifications;

  /// No description provided for @noP2pSwaps.
  ///
  /// In en, this message translates to:
  /// **'No P2P swaps'**
  String get noP2pSwaps;

  /// No description provided for @noPeersFound.
  ///
  /// In en, this message translates to:
  /// **'No peers found'**
  String get noPeersFound;

  /// No description provided for @noPendingTransactions.
  ///
  /// In en, this message translates to:
  /// **'No pending transactions'**
  String get noPendingTransactions;

  /// No description provided for @noProjectsFound.
  ///
  /// In en, this message translates to:
  /// **'No projects found'**
  String get noProjectsFound;

  /// No description provided for @noProjectsYet.
  ///
  /// In en, this message translates to:
  /// **'No projects yet'**
  String get noProjectsYet;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get noResults;

  /// No description provided for @noRewardsCollect.
  ///
  /// In en, this message translates to:
  /// **'No rewards to collect'**
  String get noRewardsCollect;

  /// No description provided for @noRewardsInLastWeek.
  ///
  /// In en, this message translates to:
  /// **'No rewards in the last week'**
  String get noRewardsInLastWeek;

  /// No description provided for @noSwapsYet.
  ///
  /// In en, this message translates to:
  /// **'No swaps yet'**
  String get noSwapsYet;

  /// No description provided for @notBackedUp.
  ///
  /// In en, this message translates to:
  /// **'Not Backed Up'**
  String get notBackedUp;

  /// No description provided for @notDelegated.
  ///
  /// In en, this message translates to:
  /// **'Not delegated'**
  String get notDelegated;

  /// No description provided for @noTokensYet.
  ///
  /// In en, this message translates to:
  /// **'No tokens yet'**
  String get noTokensYet;

  /// No description provided for @noTransactionsYet.
  ///
  /// In en, this message translates to:
  /// **'No transactions yet'**
  String get noTransactionsYet;

  /// No description provided for @noVotesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} No votes'**
  String noVotesCount(int count);

  /// No description provided for @noWalletAddressSelected.
  ///
  /// In en, this message translates to:
  /// **'No wallet address is selected.'**
  String get noWalletAddressSelected;

  /// No description provided for @noZtsTokensAvailable.
  ///
  /// In en, this message translates to:
  /// **'No ZTS tokens available'**
  String get noZtsTokensAvailable;

  /// No description provided for @node.
  ///
  /// In en, this message translates to:
  /// **'Node'**
  String get node;

  /// No description provided for @nodeAddressCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Node address can\'t be empty'**
  String get nodeAddressCannotBeEmpty;

  /// No description provided for @nodeAddressWithPort.
  ///
  /// In en, this message translates to:
  /// **'Node address with port'**
  String get nodeAddressWithPort;

  /// No description provided for @nodeAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'Node already exists'**
  String get nodeAlreadyExists;

  /// No description provided for @nodeAlreadyExistsNamed.
  ///
  /// In en, this message translates to:
  /// **'Node {node} already exists'**
  String nodeAlreadyExistsNamed(String node);

  /// No description provided for @nodeAndChainChangedLaterInSettings.
  ///
  /// In en, this message translates to:
  /// **'Node and chain can be changed later in Settings.'**
  String get nodeAndChainChangedLaterInSettings;

  /// No description provided for @nodeDataAndNotificationsLabelsStay.
  ///
  /// In en, this message translates to:
  /// **'Node data and notifications. Labels, contacts, favorites, and paired apps stay.'**
  String get nodeDataAndNotificationsLabelsStay;

  /// No description provided for @nodeHasDifferentChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'The node {node} you are connecting to has a different chain identifier {nodeChainId} than the current client chain identifier {currentChainId}'**
  String nodeHasDifferentChainIdentifier(
    String node,
    int nodeChainId,
    int currentChainId,
  );

  /// No description provided for @nodeHasTooManyCharacters.
  ///
  /// In en, this message translates to:
  /// **'The node has more than {maxLength} characters'**
  String nodeHasTooManyCharacters(int maxLength);

  /// No description provided for @nodeInformationUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Node information is unavailable'**
  String get nodeInformationUnavailable;

  /// No description provided for @nodeManagement.
  ///
  /// In en, this message translates to:
  /// **'Node Management'**
  String get nodeManagement;

  /// No description provided for @nodeMomentumsBehind.
  ///
  /// In en, this message translates to:
  /// **'Node is {count} momentums behind.'**
  String nodeMomentumsBehind(int count);

  /// No description provided for @nodeNotSynced.
  ///
  /// In en, this message translates to:
  /// **'Node is not synced'**
  String get nodeNotSynced;

  /// No description provided for @nodeSelection.
  ///
  /// In en, this message translates to:
  /// **'Node selection'**
  String get nodeSelection;

  /// No description provided for @nodes.
  ///
  /// In en, this message translates to:
  /// **'Nodes'**
  String get nodes;

  /// No description provided for @nonAlphanetChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Non-alphanet chain identifier'**
  String get nonAlphanetChainIdentifier;

  /// No description provided for @noneCaps.
  ///
  /// In en, this message translates to:
  /// **'NONE'**
  String get noneCaps;

  /// No description provided for @noneOffChainOne.
  ///
  /// In en, this message translates to:
  /// **'None (off chain 1)'**
  String get noneOffChainOne;

  /// No description provided for @noneYet.
  ///
  /// In en, this message translates to:
  /// **'None yet'**
  String get noneYet;

  /// No description provided for @normal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get normal;

  /// No description provided for @notAValidKeystoreFile.
  ///
  /// In en, this message translates to:
  /// **'Not a valid keystore file'**
  String get notAValidKeystoreFile;

  /// No description provided for @notConfigured.
  ///
  /// In en, this message translates to:
  /// **'Not configured'**
  String get notConfigured;

  /// No description provided for @notConnectedToNetwork.
  ///
  /// In en, this message translates to:
  /// **'Not connected to the network'**
  String get notConnectedToNetwork;

  /// No description provided for @notEnoughMomentums.
  ///
  /// In en, this message translates to:
  /// **'Not enough momentums'**
  String get notEnoughMomentums;

  /// No description provided for @notEnoughYesVotes.
  ///
  /// In en, this message translates to:
  /// **'Not enough yes votes'**
  String get notEnoughYesVotes;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @now.
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get now;

  /// No description provided for @numberOfDecimals.
  ///
  /// In en, this message translates to:
  /// **'Number of decimals: {number}'**
  String numberOfDecimals(Object number);

  /// No description provided for @numberRequired.
  ///
  /// In en, this message translates to:
  /// **'Number required'**
  String get numberRequired;

  /// No description provided for @ofAmount.
  ///
  /// In en, this message translates to:
  /// **'of {amount}'**
  String ofAmount(String amount);

  /// No description provided for @ofAmountSymbol.
  ///
  /// In en, this message translates to:
  /// **'of {amount} {symbol}'**
  String ofAmountSymbol(String amount, String symbol);

  /// No description provided for @ofInactivity.
  ///
  /// In en, this message translates to:
  /// **'Of inactivity'**
  String get ofInactivity;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @offReceiveEachTransactionByHand.
  ///
  /// In en, this message translates to:
  /// **'Off: receive each transaction by hand'**
  String get offReceiveEachTransactionByHand;

  /// No description provided for @offline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offline;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @oldest.
  ///
  /// In en, this message translates to:
  /// **'Oldest'**
  String get oldest;

  /// No description provided for @oldestSwapDeletedWhenFull.
  ///
  /// In en, this message translates to:
  /// **'The oldest swap entry will be deleted when a new swap is started.'**
  String get oldestSwapDeletedWhenFull;

  /// No description provided for @on.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get on;

  /// No description provided for @onByDefaultWalletDeletedAfterLimit.
  ///
  /// In en, this message translates to:
  /// **'On by default. The wallet file is deleted after the limit. Back up the seed first.'**
  String get onByDefaultWalletDeletedAfterLimit;

  /// No description provided for @onClose.
  ///
  /// In en, this message translates to:
  /// **'On close'**
  String get onClose;

  /// No description provided for @onScreenQrScanner.
  ///
  /// In en, this message translates to:
  /// **'On-screen QR Scanner'**
  String get onScreenQrScanner;

  /// No description provided for @oneBlockWithOptionalMessage.
  ///
  /// In en, this message translates to:
  /// **'One account block with optional UTF-8 message'**
  String get oneBlockWithOptionalMessage;

  /// No description provided for @oneWalletEveryAddress.
  ///
  /// In en, this message translates to:
  /// **'One wallet, every address you will need.'**
  String get oneWalletEveryAddress;

  /// No description provided for @onlyAccepted.
  ///
  /// In en, this message translates to:
  /// **'Only accepted'**
  String get onlyAccepted;

  /// No description provided for @onlyMacOsSupported.
  ///
  /// In en, this message translates to:
  /// **'Only macOS is supported at the moment'**
  String get onlyMacOsSupported;

  /// No description provided for @open.
  ///
  /// In en, this message translates to:
  /// **'open'**
  String get open;

  /// No description provided for @openDataFolder.
  ///
  /// In en, this message translates to:
  /// **'Open data folder'**
  String get openDataFolder;

  /// No description provided for @openReleasePage.
  ///
  /// In en, this message translates to:
  /// **'Open release page'**
  String get openReleasePage;

  /// No description provided for @openSettingsAppsToConnect.
  ///
  /// In en, this message translates to:
  /// **'Open Settings · Apps to connect to {uri}'**
  String openSettingsAppsToConnect(String uri);

  /// No description provided for @openWallet.
  ///
  /// In en, this message translates to:
  /// **'Open wallet'**
  String get openWallet;

  /// No description provided for @options.
  ///
  /// In en, this message translates to:
  /// **'Options'**
  String get options;

  /// No description provided for @originals.
  ///
  /// In en, this message translates to:
  /// **'Originals'**
  String get originals;

  /// No description provided for @otherAddresses.
  ///
  /// In en, this message translates to:
  /// **'Other addresses'**
  String get otherAddresses;

  /// No description provided for @otherWalletOptions.
  ///
  /// In en, this message translates to:
  /// **'Other wallet options'**
  String get otherWalletOptions;

  /// No description provided for @ownZtsToken.
  ///
  /// In en, this message translates to:
  /// **'You own this ZTS token'**
  String get ownZtsToken;

  /// No description provided for @owner.
  ///
  /// In en, this message translates to:
  /// **'Owner'**
  String get owner;

  /// No description provided for @ownerWithAddress.
  ///
  /// In en, this message translates to:
  /// **'Owner {address}'**
  String ownerWithAddress(String address);

  /// No description provided for @p2pSeedersOptional.
  ///
  /// In en, this message translates to:
  /// **'P2P seeders (optional)'**
  String get p2pSeedersOptional;

  /// No description provided for @p2pSwapCounterpartyAddressDescription.
  ///
  /// In en, this message translates to:
  /// **'The address of the trading partner for the swap.'**
  String get p2pSwapCounterpartyAddressDescription;

  /// No description provided for @p2pSwapFillDetails.
  ///
  /// In en, this message translates to:
  /// **'Fill in the swap details'**
  String get p2pSwapFillDetails;

  /// No description provided for @p2pSwapGeneratingPlasma.
  ///
  /// In en, this message translates to:
  /// **'Please wait while Plasma is generated'**
  String get p2pSwapGeneratingPlasma;

  /// No description provided for @p2pSwapHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} hours'**
  String p2pSwapHours(Object hours);

  /// No description provided for @p2pSwapJoinDescription.
  ///
  /// In en, this message translates to:
  /// **'Join a native swap started by a counterparty.'**
  String get p2pSwapJoinDescription;

  /// No description provided for @p2pSwapMachineOnly.
  ///
  /// In en, this message translates to:
  /// **'The swap must be completed on this machine.'**
  String get p2pSwapMachineOnly;

  /// No description provided for @p2pSwapOptionsDescription.
  ///
  /// In en, this message translates to:
  /// **'Starting and joining P2P swaps can be done from this card.'**
  String get p2pSwapOptionsDescription;

  /// No description provided for @p2pSwapOptionsTitle.
  ///
  /// In en, this message translates to:
  /// **'P2P Swap Options'**
  String get p2pSwapOptionsTitle;

  /// No description provided for @p2pSwapOwnAddressError.
  ///
  /// In en, this message translates to:
  /// **'Cannot swap with your own address'**
  String get p2pSwapOwnAddressError;

  /// Explains when the user can reclaim funds if the counterparty does not join the swap.
  ///
  /// In en, this message translates to:
  /// **'You can reclaim your funds in <highlight>{duration}</highlight> if the counterparty fails to join the swap.'**
  String p2pSwapReclaimFunds(String duration);

  /// No description provided for @p2pSwapStart.
  ///
  /// In en, this message translates to:
  /// **'Start swap'**
  String get p2pSwapStart;

  /// No description provided for @p2pSwapStartDescription.
  ///
  /// In en, this message translates to:
  /// **'Start a native swap with a counterparty.'**
  String get p2pSwapStartDescription;

  /// No description provided for @p2pSwapWaitForCounterparty.
  ///
  /// In en, this message translates to:
  /// **'After starting the swap, wait for the counterparty to join the swap with the agreed upon amount.'**
  String get p2pSwapWaitForCounterparty;

  /// No description provided for @p2pSwapWarningDescription.
  ///
  /// In en, this message translates to:
  /// **'Please note that the P2P swap is an experimental feature and may result in funds being lost.\n\nUse the feature with caution and consider splitting large swaps into multiple smaller ones.'**
  String get p2pSwapWarningDescription;

  /// No description provided for @p2pSwapWarningTitle.
  ///
  /// In en, this message translates to:
  /// **'Before continuing'**
  String get p2pSwapWarningTitle;

  /// No description provided for @p2pSwaps.
  ///
  /// In en, this message translates to:
  /// **'P2P Swaps'**
  String get p2pSwaps;

  /// No description provided for @p2pSwapsConductedWithWallet.
  ///
  /// In en, this message translates to:
  /// **'This card displays a list of P2P swaps that have been conducted with this wallet.'**
  String get p2pSwapsConductedWithWallet;

  /// No description provided for @pages.
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get pages;

  /// No description provided for @pagesLowercase.
  ///
  /// In en, this message translates to:
  /// **'pages'**
  String get pagesLowercase;

  /// No description provided for @pagesOnThisComputerMayConnect.
  ///
  /// In en, this message translates to:
  /// **'Pages on this computer may ask to connect.'**
  String get pagesOnThisComputerMayConnect;

  /// No description provided for @paid.
  ///
  /// In en, this message translates to:
  /// **'Paid'**
  String get paid;

  /// No description provided for @pair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get pair;

  /// No description provided for @pairingFailed.
  ///
  /// In en, this message translates to:
  /// **'Pairing failed'**
  String get pairingFailed;

  /// No description provided for @pairingTopic.
  ///
  /// In en, this message translates to:
  /// **'Pairing Topic'**
  String get pairingTopic;

  /// No description provided for @pairWithDapp.
  ///
  /// In en, this message translates to:
  /// **'Pair with dApp'**
  String get pairWithDapp;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordNotStrongEnough.
  ///
  /// In en, this message translates to:
  /// **'Password not strong enough'**
  String get passwordNotStrongEnough;

  /// No description provided for @passwordRequiredToUnlockWallet.
  ///
  /// In en, this message translates to:
  /// **'This is the password that will be required to unlock the wallet'**
  String get passwordRequiredToUnlockWallet;

  /// No description provided for @passwordStillWorksLater.
  ///
  /// In en, this message translates to:
  /// **'The password still works. Later.'**
  String get passwordStillWorksLater;

  /// No description provided for @passwordsDoNotMatch.
  ///
  /// In en, this message translates to:
  /// **'Passwords do not match'**
  String get passwordsDoNotMatch;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// No description provided for @pasteFromClipboard.
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get pasteFromClipboard;

  /// No description provided for @pasteWalletConnectLinkHere.
  ///
  /// In en, this message translates to:
  /// **'Paste the WalletConnect link here'**
  String get pasteWalletConnectLinkHere;

  /// No description provided for @pathsPlatformWalletType.
  ///
  /// In en, this message translates to:
  /// **'Paths, platform, wallet type'**
  String get pathsPlatformWalletType;

  /// No description provided for @peers.
  ///
  /// In en, this message translates to:
  /// **'Peers'**
  String get peers;

  /// No description provided for @peersAvailable.
  ///
  /// In en, this message translates to:
  /// **'Peers available'**
  String get peersAvailable;

  /// No description provided for @peersConnected.
  ///
  /// In en, this message translates to:
  /// **'Peers connected'**
  String get peersConnected;

  /// No description provided for @pending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get pending;

  /// No description provided for @pendingTransactionsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the pending transactions (including ZTS tokens) for the selected address'**
  String get pendingTransactionsDescription;

  /// No description provided for @pendingTransactionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Pending Transactions'**
  String get pendingTransactionsTitle;

  /// No description provided for @percentageDelegationRewardsGiven.
  ///
  /// In en, this message translates to:
  /// **'Percentage of delegation rewards given to the delegators'**
  String get percentageDelegationRewardsGiven;

  /// No description provided for @percentageOfMomentumRewards.
  ///
  /// In en, this message translates to:
  /// **'Percentage of momentum rewards given to the delegators'**
  String get percentageOfMomentumRewards;

  /// No description provided for @permissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Permission required'**
  String get permissionRequired;

  /// No description provided for @phaseBelongsToProject.
  ///
  /// In en, this message translates to:
  /// **'This phase belongs to Project ID {projectId}'**
  String phaseBelongsToProject(String projectId);

  /// No description provided for @phaseDescription.
  ///
  /// In en, this message translates to:
  /// **'Phase description'**
  String get phaseDescription;

  /// No description provided for @phaseDetails.
  ///
  /// In en, this message translates to:
  /// **'Phase details'**
  String get phaseDetails;

  /// No description provided for @phaseList.
  ///
  /// In en, this message translates to:
  /// **'Phase List'**
  String get phaseList;

  /// No description provided for @phaseName.
  ///
  /// In en, this message translates to:
  /// **'Phase name'**
  String get phaseName;

  /// No description provided for @phaseNeedsVoting.
  ///
  /// In en, this message translates to:
  /// **'Phase needs voting'**
  String get phaseNeedsVoting;

  /// No description provided for @phaseUrl.
  ///
  /// In en, this message translates to:
  /// **'Phase URL'**
  String get phaseUrl;

  /// No description provided for @phases.
  ///
  /// In en, this message translates to:
  /// **'Phases'**
  String get phases;

  /// No description provided for @pickAnother.
  ///
  /// In en, this message translates to:
  /// **'Pick another'**
  String get pickAnother;

  /// No description provided for @pickedFromWhatYourNodeReports.
  ///
  /// In en, this message translates to:
  /// **'Picked from what your node reports, so the node can steer it. Two blocks, two confirmations on a hardware wallet.'**
  String get pickedFromWhatYourNodeReports;

  /// No description provided for @pillar.
  ///
  /// In en, this message translates to:
  /// **'Pillar'**
  String get pillar;

  /// No description provided for @pillarCollectDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays your current Pillar rewards (either from your Pillar Node or from your delegation) that are ready to be collected. If there are any rewards available, you will be able to collect them. In order to receive rewards, the Pillar Node needs to be not only registered in the network, but also deployed (use znn-controller for this operation) and it must produce momentums'**
  String get pillarCollectDescription;

  /// No description provided for @pillarCollectTitle.
  ///
  /// In en, this message translates to:
  /// **'Pillar Collect'**
  String get pillarCollectTitle;

  /// No description provided for @pillarDelegationError.
  ///
  /// In en, this message translates to:
  /// **'Pillar delegation error'**
  String get pillarDelegationError;

  /// No description provided for @pillarDetails.
  ///
  /// In en, this message translates to:
  /// **'Pillar details'**
  String get pillarDetails;

  /// No description provided for @pillarMomentumAddress.
  ///
  /// In en, this message translates to:
  /// **'Pillar momentum address'**
  String get pillarMomentumAddress;

  /// No description provided for @pillarMomentumRewards.
  ///
  /// In en, this message translates to:
  /// **'Pillar momentum rewards'**
  String get pillarMomentumRewards;

  /// No description provided for @pillarName.
  ///
  /// In en, this message translates to:
  /// **'Pillar name'**
  String get pillarName;

  /// No description provided for @pillarNameAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'Pillar name already exists'**
  String get pillarNameAlreadyExists;

  /// No description provided for @pillarProducerAddress.
  ///
  /// In en, this message translates to:
  /// **'Pillar producer address'**
  String get pillarProducerAddress;

  /// No description provided for @pillarProducerAddressDifferentSeed.
  ///
  /// In en, this message translates to:
  /// **'Pillar producer address must be generated from a different seed'**
  String get pillarProducerAddressDifferentSeed;

  /// No description provided for @pillarRegistered.
  ///
  /// In en, this message translates to:
  /// **'Pillar registered'**
  String get pillarRegistered;

  /// No description provided for @pillarRewardAddress.
  ///
  /// In en, this message translates to:
  /// **'Pillar reward address'**
  String get pillarRewardAddress;

  /// No description provided for @pillarRewardsBlockCreated.
  ///
  /// In en, this message translates to:
  /// **'Successfully created block for collecting the pillar rewards. It will take at least 30 seconds for the data to update and to be able to receive the rewards.'**
  String get pillarRewardsBlockCreated;

  /// No description provided for @pillarRewardsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays a chart with your Pillar rewards. Pillar rewards are generated either by operating a Pillar Node or from delegations to a Pillar Node'**
  String get pillarRewardsDescription;

  /// No description provided for @pillarRewardsTitle.
  ///
  /// In en, this message translates to:
  /// **'Pillar Rewards'**
  String get pillarRewardsTitle;

  /// No description provided for @pillarStats.
  ///
  /// In en, this message translates to:
  /// **'Pillar Stats'**
  String get pillarStats;

  /// No description provided for @pillarUpdate.
  ///
  /// In en, this message translates to:
  /// **'Pillar update'**
  String get pillarUpdate;

  /// No description provided for @pillarUpdated.
  ///
  /// In en, this message translates to:
  /// **'Pillar updated'**
  String get pillarUpdated;

  /// No description provided for @pillars.
  ///
  /// In en, this message translates to:
  /// **'Pillars'**
  String get pillars;

  /// No description provided for @pillarsCanStillVote.
  ///
  /// In en, this message translates to:
  /// **'{count} Pillars that can still cast a vote'**
  String pillarsCanStillVote(int count);

  /// No description provided for @pillarsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the number of active Pillars in the network'**
  String get pillarsDescription;

  /// No description provided for @pillarsListDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays Pillar Nodes that are currently active in the network. The list contains the name of the Pillar, the associated producer address, the weight (total number of delegations) and your delegation status. You can choose to delegate your {kZnnCoinSymbol} balance to any Pillar in order to receive delegation rewards in {kZnnCoinSymbol}. You can undelegate the balance at any time, without any penalties. Minimum delegation amount is 1 {kZnnCoinSymbol} per address'**
  String pillarsListDescription(Object kZnnCoinSymbol);

  /// No description provided for @pillarsListTitle.
  ///
  /// In en, this message translates to:
  /// **'Pillars List'**
  String get pillarsListTitle;

  /// No description provided for @pillarsTitle.
  ///
  /// In en, this message translates to:
  /// **'Pillars'**
  String get pillarsTitle;

  /// No description provided for @pillarsWithNumber.
  ///
  /// In en, this message translates to:
  /// **'Pillars: {number}'**
  String pillarsWithNumber(Object number);

  /// No description provided for @plannedRate.
  ///
  /// In en, this message translates to:
  /// **'Planned rate'**
  String get plannedRate;

  /// No description provided for @plasma.
  ///
  /// In en, this message translates to:
  /// **'Plasma'**
  String get plasma;

  /// No description provided for @plasmaCheck.
  ///
  /// In en, this message translates to:
  /// **'Plasma Check'**
  String get plasmaCheck;

  /// No description provided for @plasmaFusingError.
  ///
  /// In en, this message translates to:
  /// **'Error while fusing Plasma'**
  String get plasmaFusingError;

  /// No description provided for @plasmaGenerationIdle.
  ///
  /// In en, this message translates to:
  /// **'Plasma generation idle'**
  String get plasmaGenerationIdle;

  /// No description provided for @plasmaStatsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about current Plasma level for each wallet address. Plasma is used as an anti-spam mechanism. More Plasma you have per address, more transactions you will be able to send or receive on that address. Low or insufficient Plasma will require proof-of-work for generation. Fuse 10 {kQsrCoinSymbol} or more in order to obtain Plasma for any given address\n\nInsufficient Plasma: Proof-of-work for Plasma generation; limited to 1 transaction per momentum\nLow Plasma: between 10 and 50 {kQsrCoinSymbol}\nAverage Plasma: between 50 and 119 {kQsrCoinSymbol}\nHigh Plasma: over 120 {kQsrCoinSymbol}; recommended to make complex transactions (deploy Pillars, Sentinels, staking and issuing ZTS tokens)'**
  String plasmaStatsDescription(Object kQsrCoinSymbol);

  /// No description provided for @plasmaStatsTitle.
  ///
  /// In en, this message translates to:
  /// **'Plasma Stats'**
  String get plasmaStatsTitle;

  /// No description provided for @playLaunch.
  ///
  /// In en, this message translates to:
  /// **'Play launch'**
  String get playLaunch;

  /// No description provided for @pleaseScanValidWalletConnectQr.
  ///
  /// In en, this message translates to:
  /// **'Please scan a valid WalletConnect QR code'**
  String get pleaseScanValidWalletConnectQr;

  /// No description provided for @powWillBeGenerated.
  ///
  /// In en, this message translates to:
  /// **'PoW will be generated (usually about 25 s)'**
  String get powWillBeGenerated;

  /// No description provided for @preferences.
  ///
  /// In en, this message translates to:
  /// **'Preferences'**
  String get preferences;

  /// No description provided for @pressToReceive.
  ///
  /// In en, this message translates to:
  /// **'Press to receive the transaction'**
  String get pressToReceive;

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @previousUnlockAttemptDidNotFinish.
  ///
  /// In en, this message translates to:
  /// **'The previous unlock attempt did not finish. Please try again.'**
  String get previousUnlockAttemptDidNotFinish;

  /// No description provided for @privacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Privacy screen'**
  String get privacyScreen;

  /// No description provided for @privacyScreenDescription.
  ///
  /// In en, this message translates to:
  /// **'Hide wallet content in the app switcher and block screenshots'**
  String get privacyScreenDescription;

  /// No description provided for @proceedAnyway.
  ///
  /// In en, this message translates to:
  /// **'Proceed anyway'**
  String get proceedAnyway;

  /// No description provided for @producedOfExpectedMomentums.
  ///
  /// In en, this message translates to:
  /// **'{produced} of {expected} · {uptime}%'**
  String producedOfExpectedMomentums(
    String produced,
    String expected,
    String uptime,
  );

  /// No description provided for @producer.
  ///
  /// In en, this message translates to:
  /// **'Producer'**
  String get producer;

  /// No description provided for @producerAddress.
  ///
  /// In en, this message translates to:
  /// **'Producer Address'**
  String get producerAddress;

  /// No description provided for @producerSection.
  ///
  /// In en, this message translates to:
  /// **'Producer section'**
  String get producerSection;

  /// No description provided for @producing.
  ///
  /// In en, this message translates to:
  /// **'Producing'**
  String get producing;

  /// No description provided for @project.
  ///
  /// In en, this message translates to:
  /// **'Project'**
  String get project;

  /// No description provided for @projectCreation.
  ///
  /// In en, this message translates to:
  /// **'Project creation'**
  String get projectCreation;

  /// No description provided for @projectDescription.
  ///
  /// In en, this message translates to:
  /// **'Project description'**
  String get projectDescription;

  /// No description provided for @projectDetails.
  ///
  /// In en, this message translates to:
  /// **'Project details'**
  String get projectDetails;

  /// No description provided for @projectHasNoPhases.
  ///
  /// In en, this message translates to:
  /// **'The project has no phases'**
  String get projectHasNoPhases;

  /// No description provided for @projectList.
  ///
  /// In en, this message translates to:
  /// **'Project List'**
  String get projectList;

  /// No description provided for @projectName.
  ///
  /// In en, this message translates to:
  /// **'Project name'**
  String get projectName;

  /// No description provided for @projectStats.
  ///
  /// In en, this message translates to:
  /// **'Project Stats'**
  String get projectStats;

  /// No description provided for @projectSubmitted.
  ///
  /// In en, this message translates to:
  /// **'Project submitted'**
  String get projectSubmitted;

  /// No description provided for @projectUrl.
  ///
  /// In en, this message translates to:
  /// **'Project URL'**
  String get projectUrl;

  /// No description provided for @projects.
  ///
  /// In en, this message translates to:
  /// **'Projects'**
  String get projects;

  /// No description provided for @protectYourWallet.
  ///
  /// In en, this message translates to:
  /// **'Protect your wallet'**
  String get protectYourWallet;

  /// No description provided for @publicKey.
  ///
  /// In en, this message translates to:
  /// **'Public Key'**
  String get publicKey;

  /// No description provided for @qrCarriesAmount.
  ///
  /// In en, this message translates to:
  /// **'The QR carries the amount. Syrius and the extension read it.'**
  String get qrCarriesAmount;

  /// No description provided for @qrCodeScanFailed.
  ///
  /// In en, this message translates to:
  /// **'QR code scan failed'**
  String get qrCodeScanFailed;

  /// No description provided for @qsrAmount.
  ///
  /// In en, this message translates to:
  /// **'QSR Amount'**
  String get qsrAmount;

  /// No description provided for @quasarTransactions.
  ///
  /// In en, this message translates to:
  /// **'{quasar} transactions'**
  String quasarTransactions(Object quasar);

  /// No description provided for @quickNavigationHint.
  ///
  /// In en, this message translates to:
  /// **'Jump to a page, action, or address...'**
  String get quickNavigationHint;

  /// No description provided for @quorum.
  ///
  /// In en, this message translates to:
  /// **'Quorum'**
  String get quorum;

  /// No description provided for @quorumAchieved.
  ///
  /// In en, this message translates to:
  /// **'Quorum achieved'**
  String get quorumAchieved;

  /// No description provided for @quorumNotAchieved.
  ///
  /// In en, this message translates to:
  /// **'Quorum not achieved'**
  String get quorumNotAchieved;

  /// No description provided for @randomAlien.
  ///
  /// In en, this message translates to:
  /// **'A random alien'**
  String get randomAlien;

  /// No description provided for @rank.
  ///
  /// In en, this message translates to:
  /// **'Rank'**
  String get rank;

  /// No description provided for @rate.
  ///
  /// In en, this message translates to:
  /// **'Rate'**
  String get rate;

  /// No description provided for @ratePlannerNotLockedInHtlc.
  ///
  /// In en, this message translates to:
  /// **'Rate planner only — not locked in your HTLC deposit.'**
  String get ratePlannerNotLockedInHtlc;

  /// No description provided for @reachable.
  ///
  /// In en, this message translates to:
  /// **'Reachable'**
  String get reachable;

  /// No description provided for @ready.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get ready;

  /// No description provided for @realtimeStats.
  ///
  /// In en, this message translates to:
  /// **'Realtime Stats'**
  String get realtimeStats;

  /// No description provided for @realtimeStatsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the number of {kZnnCoinSymbol} and {kQsrCoinSymbol} transactions. For example, a delegation is considered a {kZnnCoinSymbol} transaction from the network\'s perspective. Every interaction with the network embedded contracts is internally considered a transaction'**
  String realtimeStatsDescription(Object kQsrCoinSymbol, Object kZnnCoinSymbol);

  /// No description provided for @receive.
  ///
  /// In en, this message translates to:
  /// **'Receive'**
  String get receive;

  /// No description provided for @receiveAddress.
  ///
  /// In en, this message translates to:
  /// **'Receive address'**
  String get receiveAddress;

  /// No description provided for @receiveSwappedFundsToAddress.
  ///
  /// In en, this message translates to:
  /// **'You will receive the swapped funds to this address.'**
  String get receiveSwappedFundsToAddress;

  /// No description provided for @receiveTransactionFailed.
  ///
  /// In en, this message translates to:
  /// **'Receive transaction failed'**
  String get receiveTransactionFailed;

  /// No description provided for @received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get received;

  /// No description provided for @receivedInLastSevenDaysFound.
  ///
  /// In en, this message translates to:
  /// **'Received something in the last 7 days · {count} found'**
  String receivedInLastSevenDaysFound(int count);

  /// No description provided for @receiver.
  ///
  /// In en, this message translates to:
  /// **'Receiver'**
  String get receiver;

  /// No description provided for @receiving.
  ///
  /// In en, this message translates to:
  /// **'Receiving'**
  String get receiving;

  /// No description provided for @receivingWrongTokenOrAmount.
  ///
  /// In en, this message translates to:
  /// **'I\'m receiving the wrong token or amount.'**
  String get receivingWrongTokenOrAmount;

  /// No description provided for @recent.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get recent;

  /// No description provided for @recipient.
  ///
  /// In en, this message translates to:
  /// **'Recipient'**
  String get recipient;

  /// No description provided for @recipientAddress.
  ///
  /// In en, this message translates to:
  /// **'Recipient Address'**
  String get recipientAddress;

  /// No description provided for @reclaimDeposit.
  ///
  /// In en, this message translates to:
  /// **'Reclaim deposit'**
  String get reclaimDeposit;

  /// No description provided for @reclaimExpiredDepositWithId.
  ///
  /// In en, this message translates to:
  /// **'If you have lost access to the machine that a swap was started on, the expired deposit can be reclaimed with the deposit ID.\n\nIf you don\'t have the deposit ID, please refer to the swap tutorial for instructions on how to find it using a block explorer.'**
  String get reclaimExpiredDepositWithId;

  /// No description provided for @reclaimFunds.
  ///
  /// In en, this message translates to:
  /// **'Reclaim funds'**
  String get reclaimFunds;

  /// No description provided for @reclaimFundsIfCounterpartyFails.
  ///
  /// In en, this message translates to:
  /// **'You can reclaim your funds if the counterparty fails to complete the swap.'**
  String get reclaimFundsIfCounterpartyFails;

  /// No description provided for @reclaimTransactionSentFundsShortly.
  ///
  /// In en, this message translates to:
  /// **'Reclaim transaction sent. You will receive the funds shortly.'**
  String get reclaimTransactionSentFundsShortly;

  /// No description provided for @reclaimable.
  ///
  /// In en, this message translates to:
  /// **'Reclaimable'**
  String get reclaimable;

  /// No description provided for @reclaimableFunds.
  ///
  /// In en, this message translates to:
  /// **'Reclaimable funds'**
  String get reclaimableFunds;

  /// No description provided for @reclaimed.
  ///
  /// In en, this message translates to:
  /// **'Reclaimed'**
  String get reclaimed;

  /// No description provided for @reclaimingFundsPleaseWait.
  ///
  /// In en, this message translates to:
  /// **'Reclaiming. This will take a moment.'**
  String get reclaimingFundsPleaseWait;

  /// No description provided for @reconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get reconnect;

  /// No description provided for @recoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Recovery Phrase'**
  String get recoveryPhrase;

  /// No description provided for @recoveryPhraseHiddenForSecurity.
  ///
  /// In en, this message translates to:
  /// **'Recovery phrase hidden for your security. Authenticate again to view.'**
  String get recoveryPhraseHiddenForSecurity;

  /// No description provided for @recoveryPhraseOrEncryptedVault.
  ///
  /// In en, this message translates to:
  /// **'Recovery phrase or encrypted Seed Vault'**
  String get recoveryPhraseOrEncryptedVault;

  /// No description provided for @recoveryPhraseVerifiedStoreOffline.
  ///
  /// In en, this message translates to:
  /// **'Your recovery phrase has been verified. Store it somewhere safe and offline.'**
  String get recoveryPhraseVerifiedStoreOffline;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @refreshLowercase.
  ///
  /// In en, this message translates to:
  /// **'refresh'**
  String get refreshLowercase;

  /// No description provided for @register.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get register;

  /// No description provided for @registerAnotherPillar.
  ///
  /// In en, this message translates to:
  /// **'Register another Pillar'**
  String get registerAnotherPillar;

  /// No description provided for @registerPillar.
  ///
  /// In en, this message translates to:
  /// **'Register Pillar'**
  String get registerPillar;

  /// No description provided for @registerSentinel.
  ///
  /// In en, this message translates to:
  /// **'Register Sentinel'**
  String get registerSentinel;

  /// No description provided for @registered.
  ///
  /// In en, this message translates to:
  /// **'Registered'**
  String get registered;

  /// No description provided for @registeredUse.
  ///
  /// In en, this message translates to:
  /// **' registered. Use '**
  String get registeredUse;

  /// No description provided for @rejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected'**
  String get rejected;

  /// No description provided for @remaining.
  ///
  /// In en, this message translates to:
  /// **'Remaining'**
  String get remaining;

  /// No description provided for @remainingBudgetForNextPhases.
  ///
  /// In en, this message translates to:
  /// **'Remaining budget for the next phases is {znnAmount} {znnSymbol} and {qsrAmount} {qsrSymbol}'**
  String remainingBudgetForNextPhases(
    String znnAmount,
    String znnSymbol,
    String qsrAmount,
    String qsrSymbol,
  );

  /// No description provided for @remoteNodesMustUseEncryptedWss.
  ///
  /// In en, this message translates to:
  /// **'Remote nodes must use encrypted wss:// with a valid host and port'**
  String get remoteNodesMustUseEncryptedWss;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @removeName.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String removeName(String name);

  /// No description provided for @removeWallet.
  ///
  /// In en, this message translates to:
  /// **'Remove wallet'**
  String get removeWallet;

  /// No description provided for @removeWalletAfterWrongPasswords.
  ///
  /// In en, this message translates to:
  /// **'Remove this wallet after wrong passwords'**
  String get removeWalletAfterWrongPasswords;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @renameRemoveAdd.
  ///
  /// In en, this message translates to:
  /// **'Rename, remove, add'**
  String get renameRemoveAdd;

  /// No description provided for @renameWallet.
  ///
  /// In en, this message translates to:
  /// **'Rename wallet'**
  String get renameWallet;

  /// No description provided for @renameWalletFile.
  ///
  /// In en, this message translates to:
  /// **'Rename wallet file'**
  String get renameWalletFile;

  /// No description provided for @repeatNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Repeat new password'**
  String get repeatNewPassword;

  /// No description provided for @requestSpecificAmount.
  ///
  /// In en, this message translates to:
  /// **'Request a specific amount'**
  String get requestSpecificAmount;

  /// No description provided for @requiredForPillarSlot.
  ///
  /// In en, this message translates to:
  /// **'{coins} {kQsrCoinSymbol} required for a Pillar slot'**
  String requiredForPillarSlot(Object coins, Object kQsrCoinSymbol);

  /// No description provided for @requiredForSentinelNode.
  ///
  /// In en, this message translates to:
  /// **'{coins} {kQsrCoinSymbol} required for a Sentinel Node'**
  String requiredForSentinelNode(Object coins, Object kQsrCoinSymbol);

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @resetWallet.
  ///
  /// In en, this message translates to:
  /// **'Reset wallet'**
  String get resetWallet;

  /// No description provided for @restartEmbeddedNode.
  ///
  /// In en, this message translates to:
  /// **'Restart embedded node'**
  String get restartEmbeddedNode;

  /// No description provided for @restartEmbeddedNodeSwitchFromNode.
  ///
  /// In en, this message translates to:
  /// **'This will restart the embedded node for Chain {chainId} and switch your active connection from {node} to the embedded node.'**
  String restartEmbeddedNodeSwitchFromNode(int chainId, String node);

  /// No description provided for @restartNode.
  ///
  /// In en, this message translates to:
  /// **'Restart node'**
  String get restartNode;

  /// No description provided for @restartingEmbeddedNodeForChain.
  ///
  /// In en, this message translates to:
  /// **'Restarting embedded node for Chain {chainId}…'**
  String restartingEmbeddedNodeForChain(int chainId);

  /// No description provided for @resolvingAddressConfirmOnDevice.
  ///
  /// In en, this message translates to:
  /// **'Resolving address, please confirm the address on your hardware device'**
  String get resolvingAddressConfirmOnDevice;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @returnToProjectList.
  ///
  /// In en, this message translates to:
  /// **'Return to project list'**
  String get returnToProjectList;

  /// No description provided for @revealRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Reveal Recovery Phrase'**
  String get revealRecoveryPhrase;

  /// No description provided for @revocable.
  ///
  /// In en, this message translates to:
  /// **'Revocable'**
  String get revocable;

  /// No description provided for @revocableIn.
  ///
  /// In en, this message translates to:
  /// **'Revocable {when}'**
  String revocableIn(String when);

  /// No description provided for @revocationWindowOpen.
  ///
  /// In en, this message translates to:
  /// **'Revocation window is open'**
  String get revocationWindowOpen;

  /// No description provided for @revoked.
  ///
  /// In en, this message translates to:
  /// **'Revoked'**
  String get revoked;

  /// No description provided for @reward.
  ///
  /// In en, this message translates to:
  /// **'Reward'**
  String get reward;

  /// No description provided for @rewardAddress.
  ///
  /// In en, this message translates to:
  /// **'Reward address'**
  String get rewardAddress;

  /// No description provided for @rewardSharing.
  ///
  /// In en, this message translates to:
  /// **'Reward sharing'**
  String get rewardSharing;

  /// No description provided for @rewards.
  ///
  /// In en, this message translates to:
  /// **'Rewards'**
  String get rewards;

  /// No description provided for @running.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get running;

  /// No description provided for @sameFirstAndLastDifferentMiddle.
  ///
  /// In en, this message translates to:
  /// **'Same first and last characters, different middle.'**
  String get sameFirstAndLastDifferentMiddle;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @savedNodeReplaced.
  ///
  /// In en, this message translates to:
  /// **'Saved node replaced'**
  String get savedNodeReplaced;

  /// No description provided for @savedNodeReplacedInvalidFormat.
  ///
  /// In en, this message translates to:
  /// **'Saved node {node} is no longer supported and was replaced with {fallbackNode}. Node URLs must include only scheme, host, and port without credentials or paths.'**
  String savedNodeReplacedInvalidFormat(String node, String fallbackNode);

  /// No description provided for @savedNodeReplacedRequiresWss.
  ///
  /// In en, this message translates to:
  /// **'Saved node {node} is no longer permitted and was replaced with {fallbackNode}. Remote nodes must use encrypted wss://.'**
  String savedNodeReplacedRequiresWss(String node, String fallbackNode);

  /// No description provided for @saveQr.
  ///
  /// In en, this message translates to:
  /// **'Save QR'**
  String get saveQr;

  /// No description provided for @scanAddressOrWalletConnectQr.
  ///
  /// In en, this message translates to:
  /// **'Scan a Zenon address or WalletConnect QR code'**
  String get scanAddressOrWalletConnectQr;

  /// No description provided for @scanDevices.
  ///
  /// In en, this message translates to:
  /// **'Scan devices'**
  String get scanDevices;

  /// No description provided for @scanQr.
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get scanQr;

  /// No description provided for @scanWalletConnectQrFromDapp.
  ///
  /// In en, this message translates to:
  /// **'Scan the WalletConnect QR from the dApp'**
  String get scanWalletConnectQrFromDapp;

  /// No description provided for @scanWalletConnectQrUsingCamera.
  ///
  /// In en, this message translates to:
  /// **'Scan a WalletConnect QR code using the built-in camera of this device'**
  String get scanWalletConnectQrUsingCamera;

  /// No description provided for @scanWalletConnectQrUsingOnScreenScanner.
  ///
  /// In en, this message translates to:
  /// **'Scan the WalletConnect QR code using an on-screen QR scanner. This requires the screen recording permission'**
  String get scanWalletConnectQrUsingOnScreenScanner;

  /// No description provided for @screenRecordingPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Screen Recording permission is required to scan and process the on-screen WalletConnect QR code'**
  String get screenRecordingPermissionRequired;

  /// No description provided for @screenshotDetectedDeleteImmediately.
  ///
  /// In en, this message translates to:
  /// **'Screenshot detected — delete it from Photos and iCloud immediately'**
  String get screenshotDetectedDeleteImmediately;

  /// No description provided for @searchByIdNameDescriptionUrl.
  ///
  /// In en, this message translates to:
  /// **'Search by id, name, description, or URL'**
  String get searchByIdNameDescriptionUrl;

  /// No description provided for @searchByIdOwnerNameDescriptionUrl.
  ///
  /// In en, this message translates to:
  /// **'Search by id, owner, name, description, or URL'**
  String get searchByIdOwnerNameDescriptionUrl;

  /// No description provided for @searchPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get searchPlaceholder;

  /// No description provided for @searchScreensPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get searchScreensPlaceholder;

  /// No description provided for @searchTokenHint.
  ///
  /// In en, this message translates to:
  /// **'Search by name, symbol, owner, or token standard'**
  String get searchTokenHint;

  /// No description provided for @searching.
  ///
  /// In en, this message translates to:
  /// **'Searching'**
  String get searching;

  /// No description provided for @secondsAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} s ago'**
  String secondsAgo(int count);

  /// No description provided for @secondsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} s'**
  String secondsCount(int count);

  /// No description provided for @secret.
  ///
  /// In en, this message translates to:
  /// **'Secret'**
  String get secret;

  /// No description provided for @security.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get security;

  /// No description provided for @seeMore.
  ///
  /// In en, this message translates to:
  /// **'See more'**
  String get seeMore;

  /// No description provided for @seed.
  ///
  /// In en, this message translates to:
  /// **'Seed'**
  String get seed;

  /// No description provided for @seeders.
  ///
  /// In en, this message translates to:
  /// **'Seeders'**
  String get seeders;

  /// No description provided for @seedersCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{None} =1{1 seeder} other{{count} seeders}}'**
  String seedersCount(int count);

  /// No description provided for @seedOrFile.
  ///
  /// In en, this message translates to:
  /// **'Seed or file'**
  String get seedOrFile;

  /// No description provided for @seedOrWalletFileDroppedHere.
  ///
  /// In en, this message translates to:
  /// **'A seed, or a wallet file dropped here'**
  String get seedOrWalletFileDroppedHere;

  /// No description provided for @seedPhrase.
  ///
  /// In en, this message translates to:
  /// **'Seed phrase'**
  String get seedPhrase;

  /// No description provided for @seedVault.
  ///
  /// In en, this message translates to:
  /// **'Seed Vault'**
  String get seedVault;

  /// No description provided for @seedVaultBackupExplanation.
  ///
  /// In en, this message translates to:
  /// **'A Seed Vault is an encrypted file for backing up your Seed. The Seed is encrypted with a Seed Vault Key and cannot be accessed without it. Make sure you backup your Seed Vault in multiple offline locations (e.g. USB, external HDD) and do not lose your Seed Vault Key. If you lose the Seed Vault file or you don\'t remember the Seed Vault Key you lose access to your funds.'**
  String get seedVaultBackupExplanation;

  /// No description provided for @seedVaultExported.
  ///
  /// In en, this message translates to:
  /// **'Seed Vault successfully exported'**
  String get seedVaultExported;

  /// No description provided for @seedVaultExportedStoreSafely.
  ///
  /// In en, this message translates to:
  /// **'Your encrypted Seed Vault has been exported. Keep the file and its key stored safely offline.'**
  String get seedVaultExportedStoreSafely;

  /// No description provided for @seedVaultExportedToPath.
  ///
  /// In en, this message translates to:
  /// **'The Seed Vault was successfully exported to {path}'**
  String seedVaultExportedToPath(String path);

  /// No description provided for @seedVaultKey.
  ///
  /// In en, this message translates to:
  /// **'Seed Vault Key'**
  String get seedVaultKey;

  /// No description provided for @selectAddress.
  ///
  /// In en, this message translates to:
  /// **'Select address'**
  String get selectAddress;

  /// No description provided for @selectDefaultAddressForOperations.
  ///
  /// In en, this message translates to:
  /// **'Select the default address that will be used throughout the wallet for any network operation'**
  String get selectDefaultAddressForOperations;

  /// No description provided for @selectDuration.
  ///
  /// In en, this message translates to:
  /// **'Select duration'**
  String get selectDuration;

  /// No description provided for @selectOptionToAccessWallet.
  ///
  /// In en, this message translates to:
  /// **'Select an option to access your wallet'**
  String get selectOptionToAccessWallet;

  /// No description provided for @selectRemoteNodeExplanation.
  ///
  /// In en, this message translates to:
  /// **'Connect to a remote Zenon node to synchronize your wallet with the Network of Momentum.'**
  String get selectRemoteNodeExplanation;

  /// No description provided for @selectRowsToCancelTogether.
  ///
  /// In en, this message translates to:
  /// **'Select rows to cancel together'**
  String get selectRowsToCancelTogether;

  /// No description provided for @selectToConnectDevice.
  ///
  /// In en, this message translates to:
  /// **'Select to connect the device'**
  String get selectToConnectDevice;

  /// No description provided for @selected.
  ///
  /// In en, this message translates to:
  /// **'selected'**
  String get selected;

  /// No description provided for @selectWallet.
  ///
  /// In en, this message translates to:
  /// **'Select wallet'**
  String get selectWallet;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @sendTo.
  ///
  /// In en, this message translates to:
  /// **'Send to'**
  String get sendTo;

  /// No description provided for @sendToTypedAddressAnyway.
  ///
  /// In en, this message translates to:
  /// **'Send to the typed address anyway'**
  String get sendToTypedAddressAnyway;

  /// No description provided for @sendTransaction.
  ///
  /// In en, this message translates to:
  /// **'send transaction'**
  String get sendTransaction;

  /// No description provided for @sendWaitsUntilCaughtUp.
  ///
  /// In en, this message translates to:
  /// **'A send waits until it catches up.'**
  String get sendWaitsUntilCaughtUp;

  /// No description provided for @sender.
  ///
  /// In en, this message translates to:
  /// **'Sender'**
  String get sender;

  /// No description provided for @senderAddressDescription.
  ///
  /// In en, this message translates to:
  /// **'The address from which the transaction will be sent'**
  String get senderAddressDescription;

  /// No description provided for @sendingAmount.
  ///
  /// In en, this message translates to:
  /// **'Sending {amount} {symbol}'**
  String sendingAmount(String amount, String symbol);

  /// No description provided for @sendingTransaction.
  ///
  /// In en, this message translates to:
  /// **'Sending transaction'**
  String get sendingTransaction;

  /// No description provided for @sent.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get sent;

  /// No description provided for @sentDetails.
  ///
  /// In en, this message translates to:
  /// **'Sent {amount} {symbol} from {sender} to {recipient}'**
  String sentDetails(
    Object amount,
    Object recipient,
    Object sender,
    Object symbol,
  );

  /// No description provided for @sentinel.
  ///
  /// In en, this message translates to:
  /// **'Sentinel'**
  String get sentinel;

  /// No description provided for @sentinelAddress.
  ///
  /// In en, this message translates to:
  /// **'Sentinel Address'**
  String get sentinelAddress;

  /// No description provided for @sentinelCollectDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays your current Sentinel rewards that are ready to be collected. If there are any rewards available, you will be able to collect them. In order to receive rewards, the Sentinel Node needs to be not only registered in the network, but also deployed (use znn-controller for this operation) and it must have >90% daily uptime'**
  String get sentinelCollectDescription;

  /// No description provided for @sentinelCollectTitle.
  ///
  /// In en, this message translates to:
  /// **'Sentinel Collect'**
  String get sentinelCollectTitle;

  /// No description provided for @sentinelDetectedOnThisAddress.
  ///
  /// In en, this message translates to:
  /// **'Sentinel detected on this address'**
  String get sentinelDetectedOnThisAddress;

  /// No description provided for @sentinelRegistered.
  ///
  /// In en, this message translates to:
  /// **'Sentinel registered'**
  String get sentinelRegistered;

  /// No description provided for @sentinelRewardsBlockCreated.
  ///
  /// In en, this message translates to:
  /// **'Successfully created block for collecting the sentinel rewards. It will take at least 30 seconds for the data to update and to be able to receive the rewards.'**
  String get sentinelRewardsBlockCreated;

  /// No description provided for @sentinelRewardsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays a chart with your Sentinel rewards from your Sentinel Node'**
  String get sentinelRewardsDescription;

  /// No description provided for @sentinelRewardsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sentinel Rewards'**
  String get sentinelRewardsTitle;

  /// No description provided for @sentinelStats.
  ///
  /// In en, this message translates to:
  /// **'Sentinel Stats'**
  String get sentinelStats;

  /// No description provided for @sentinels.
  ///
  /// In en, this message translates to:
  /// **'Sentinels'**
  String get sentinels;

  /// No description provided for @sentinelsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the number of active Sentinels in the network'**
  String get sentinelsDescription;

  /// No description provided for @sentinelsListDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about the Sentinels that are currently active in the network'**
  String get sentinelsListDescription;

  /// No description provided for @sentinelsListTitle.
  ///
  /// In en, this message translates to:
  /// **'Sentinels List'**
  String get sentinelsListTitle;

  /// No description provided for @sessionTopic.
  ///
  /// In en, this message translates to:
  /// **'Session Topic'**
  String get sessionTopic;

  /// No description provided for @sessionsAndPairingsCount.
  ///
  /// In en, this message translates to:
  /// **'{sessions, plural, =1{1 session} other{{sessions} sessions}} · {pairings, plural, =1{1 pairing} other{{pairings} pairings}}'**
  String sessionsAndPairingsCount(int sessions, int pairings);

  /// No description provided for @setBudgetForProject.
  ///
  /// In en, this message translates to:
  /// **'Set a budget for the project'**
  String get setBudgetForProject;

  /// No description provided for @setPasswordToEncryptWallet.
  ///
  /// In en, this message translates to:
  /// **'Set a strong password to encrypt your wallet on this device'**
  String get setPasswordToEncryptWallet;

  /// No description provided for @setZnnNodeToConnect.
  ///
  /// In en, this message translates to:
  /// **'This card allows one to set the ZNN Node used to connect to. By default the wallet is connected to the Embedded Node. If you are running a local ZNN Node, please use the localhost option'**
  String get setZnnNodeToConnect;

  /// No description provided for @settingUpHardwareWallet.
  ///
  /// In en, this message translates to:
  /// **'Setting up hardware wallet…'**
  String get settingUpHardwareWallet;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @shareDepositIdWithCounterparty.
  ///
  /// In en, this message translates to:
  /// **'Send your deposit ID to the counterparty via a messaging service so that they can join the swap.'**
  String get shareDepositIdWithCounterparty;

  /// No description provided for @shareQr.
  ///
  /// In en, this message translates to:
  /// **'Share QR'**
  String get shareQr;

  /// No description provided for @shares.
  ///
  /// In en, this message translates to:
  /// **'Shares'**
  String get shares;

  /// No description provided for @sharing.
  ///
  /// In en, this message translates to:
  /// **'Sharing'**
  String get sharing;

  /// No description provided for @show.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get show;

  /// No description provided for @showBalances.
  ///
  /// In en, this message translates to:
  /// **'Show balances'**
  String get showBalances;

  /// No description provided for @showDetails.
  ///
  /// In en, this message translates to:
  /// **'Show details'**
  String get showDetails;

  /// No description provided for @showQr.
  ///
  /// In en, this message translates to:
  /// **'Show QR'**
  String get showQr;

  /// No description provided for @showcaseProgressOfProject.
  ///
  /// In en, this message translates to:
  /// **'Showcase the progress of your project (e.g. Git PR/commit)'**
  String get showcaseProgressOfProject;

  /// No description provided for @shownInClearAnyoneCanAccessFunds.
  ///
  /// In en, this message translates to:
  /// **'Shown on screen, in clear. Anyone with these words can access your funds.'**
  String get shownInClearAnyoneCanAccessFunds;

  /// No description provided for @shownOnScreenInClear.
  ///
  /// In en, this message translates to:
  /// **'Shown on screen, in clear'**
  String get shownOnScreenInClear;

  /// No description provided for @sign.
  ///
  /// In en, this message translates to:
  /// **'Sign'**
  String get sign;

  /// No description provided for @signAMessage.
  ///
  /// In en, this message translates to:
  /// **'Sign a message'**
  String get signAMessage;

  /// No description provided for @signFile.
  ///
  /// In en, this message translates to:
  /// **'Sign file'**
  String get signFile;

  /// No description provided for @signMessage.
  ///
  /// In en, this message translates to:
  /// **'Sign a message'**
  String get signMessage;

  /// No description provided for @signature.
  ///
  /// In en, this message translates to:
  /// **'Signature'**
  String get signature;

  /// No description provided for @signedHash.
  ///
  /// In en, this message translates to:
  /// **'Signed hash'**
  String get signedHash;

  /// No description provided for @site.
  ///
  /// In en, this message translates to:
  /// **'Site'**
  String get site;

  /// No description provided for @slotFee.
  ///
  /// In en, this message translates to:
  /// **'Slot fee'**
  String get slotFee;

  /// No description provided for @small.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get small;

  /// No description provided for @socialMedia.
  ///
  /// In en, this message translates to:
  /// **'Social Media'**
  String get socialMedia;

  /// No description provided for @someNodeInformationUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Some node information is unavailable'**
  String get someNodeInformationUnavailable;

  /// No description provided for @somethingWentWrong.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get somethingWentWrong;

  /// No description provided for @sortByLastUpdate.
  ///
  /// In en, this message translates to:
  /// **'Sort by last update'**
  String get sortByLastUpdate;

  /// No description provided for @spawn.
  ///
  /// In en, this message translates to:
  /// **'Spawn'**
  String get spawn;

  /// No description provided for @spawnAPillar.
  ///
  /// In en, this message translates to:
  /// **'Spawn a pillar'**
  String get spawnAPillar;

  /// No description provided for @spawnASentinel.
  ///
  /// In en, this message translates to:
  /// **'Spawn a sentinel'**
  String get spawnASentinel;

  /// No description provided for @spawnPillar.
  ///
  /// In en, this message translates to:
  /// **'Spawn a pillar'**
  String get spawnPillar;

  /// No description provided for @sporks.
  ///
  /// In en, this message translates to:
  /// **'Sporks'**
  String get sporks;

  /// No description provided for @sporksMode.
  ///
  /// In en, this message translates to:
  /// **'Sporks mode'**
  String get sporksMode;

  /// No description provided for @stake.
  ///
  /// In en, this message translates to:
  /// **'Stake'**
  String get stake;

  /// No description provided for @stakeCollectDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays your current staking rewards that are ready to be collected. If there are any rewards available, you will be able to collect them'**
  String get stakeCollectDescription;

  /// No description provided for @stakeCollectTitle.
  ///
  /// In en, this message translates to:
  /// **'Stake Collect'**
  String get stakeCollectTitle;

  /// No description provided for @staked.
  ///
  /// In en, this message translates to:
  /// **'Staked'**
  String get staked;

  /// Confirmation prompt shown before locking ZNN in a staking entry.
  ///
  /// In en, this message translates to:
  /// **'Stake {amount} {symbol} for {months} {months, plural, =1{month} other{months}}? Funds remain locked until {unlockDate}.'**
  String stakeLockedForDurationUntil(
    String amount,
    String symbol,
    int months,
    String unlockDate,
  );

  /// No description provided for @stakes.
  ///
  /// In en, this message translates to:
  /// **'Stakes'**
  String get stakes;

  /// No description provided for @stakesListDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about the stake entries for the selected address'**
  String get stakesListDescription;

  /// No description provided for @stakesListTitle.
  ///
  /// In en, this message translates to:
  /// **'Stakes'**
  String get stakesListTitle;

  /// No description provided for @staking.
  ///
  /// In en, this message translates to:
  /// **'Staking'**
  String get staking;

  /// No description provided for @stakingDuration.
  ///
  /// In en, this message translates to:
  /// **'Staking duration'**
  String get stakingDuration;

  /// No description provided for @stakingRewardsBlockCreated.
  ///
  /// In en, this message translates to:
  /// **'Successfully created block for collecting the staking rewards. It will take at least 30 seconds for the data to update and to be able to receive the rewards.'**
  String get stakingRewardsBlockCreated;

  /// No description provided for @stakingRewardsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays a chart with your staking rewards from your staking entries'**
  String get stakingRewardsDescription;

  /// No description provided for @stakingRewardsTitle.
  ///
  /// In en, this message translates to:
  /// **'Staking Rewards'**
  String get stakingRewardsTitle;

  /// No description provided for @stakingStats.
  ///
  /// In en, this message translates to:
  /// **'Staking Stats'**
  String get stakingStats;

  /// No description provided for @stakingStatsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the number of staking entries and the total {kZnnCoinSymbol} that you are currently staking'**
  String stakingStatsDescription(Object kZnnCoinSymbol);

  /// No description provided for @standardTwelveWordPhraseUsedByDefault.
  ///
  /// In en, this message translates to:
  /// **'A standard 12-word recovery phrase is generated by default. Enable this option to generate a 24-word phrase instead.'**
  String get standardTwelveWordPhraseUsedByDefault;

  /// No description provided for @standaloneNodeConfigProtected.
  ///
  /// In en, this message translates to:
  /// **'Existing standalone znnd settings were detected in {path}. Approve updating config.json in Settings before launching a custom chain or override.'**
  String standaloneNodeConfigProtected(String path);

  /// No description provided for @standaloneZnndConfigDetected.
  ///
  /// In en, this message translates to:
  /// **'Standalone znnd configuration detected'**
  String get standaloneZnndConfigDetected;

  /// No description provided for @startProjectByCreatingPhase.
  ///
  /// In en, this message translates to:
  /// **'Start the project by creating a phase to unlock funds'**
  String get startProjectByCreatingPhase;

  /// No description provided for @startSwap.
  ///
  /// In en, this message translates to:
  /// **'Start swap'**
  String get startSwap;

  /// No description provided for @started.
  ///
  /// In en, this message translates to:
  /// **'Started'**
  String get started;

  /// No description provided for @starting.
  ///
  /// In en, this message translates to:
  /// **'Starting'**
  String get starting;

  /// No description provided for @startingSwapPleaseWait.
  ///
  /// In en, this message translates to:
  /// **'Starting swap. This will take a moment.'**
  String get startingSwapPleaseWait;

  /// No description provided for @status.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get status;

  /// No description provided for @stopAndDeleteSyncDatabasesUntilGenesis.
  ///
  /// In en, this message translates to:
  /// **'This will stop the embedded node and delete only the chain sync databases (nom, consensus, network, log, network-private-key, LOCK) for Chain {chainId} inside:\n\n{dataPath}\n\nYour wallet files, app cache, config.json, genesis.json, and all other chains\' data will be preserved. Because no valid genesis.json is configured for Chain {chainId}, the embedded node will remain stopped until you configure one.'**
  String stopAndDeleteSyncDatabasesUntilGenesis(int chainId, String dataPath);

  /// No description provided for @stopAndRestartEmbeddedNodeForChain.
  ///
  /// In en, this message translates to:
  /// **'This will stop and restart the embedded node for Chain {chainId}, briefly interrupting the local RPC connection while it reconnects.'**
  String stopAndRestartEmbeddedNodeForChain(int chainId);

  /// No description provided for @stopDelegatingToPillar.
  ///
  /// In en, this message translates to:
  /// **'Stop delegating this address to \"{name}\"? Your ZNN remains unlocked and you can delegate again anytime.'**
  String stopDelegatingToPillar(String name);

  /// No description provided for @storeSeedVaultOfflineLocations.
  ///
  /// In en, this message translates to:
  /// **'Store your Seed Vault and Seed Vault Key in secure and separate offline locations. You will need both to access your funds'**
  String get storeSeedVaultOfflineLocations;

  /// No description provided for @submit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get submit;

  /// No description provided for @submitDonation.
  ///
  /// In en, this message translates to:
  /// **'Submit donation'**
  String get submitDonation;

  /// No description provided for @submitPhase.
  ///
  /// In en, this message translates to:
  /// **'Submit phase'**
  String get submitPhase;

  /// No description provided for @submitProject.
  ///
  /// In en, this message translates to:
  /// **'Submit project'**
  String get submitProject;

  /// No description provided for @successfully.
  ///
  /// In en, this message translates to:
  /// **'successfully'**
  String get successfully;

  /// No description provided for @successfullyAddedNode.
  ///
  /// In en, this message translates to:
  /// **'Successfully added node {node}'**
  String successfullyAddedNode(String node);

  /// No description provided for @successfullyBurned.
  ///
  /// In en, this message translates to:
  /// **'Successfully burned {amount} {symbol}'**
  String successfullyBurned(Object amount, Object symbol);

  /// No description provided for @successfullyBurnedRequestedAmount.
  ///
  /// In en, this message translates to:
  /// **'You have successfully burned the requested amount: {amount} {symbol} {hash}'**
  String successfullyBurnedRequestedAmount(
    Object amount,
    Object hash,
    Object symbol,
  );

  /// No description provided for @successfullyConnectedToNode.
  ///
  /// In en, this message translates to:
  /// **'Successfully connected to {node}'**
  String successfullyConnectedToNode(String node);

  /// No description provided for @successfullyMinted.
  ///
  /// In en, this message translates to:
  /// **'Successfully minted {amount} {symbol}'**
  String successfullyMinted(Object amount, Object symbol);

  /// No description provided for @successfullyMintedRequestedAmount.
  ///
  /// In en, this message translates to:
  /// **'You have successfully minted the requested amount: {amount} {symbol} {hash}'**
  String successfullyMintedRequestedAmount(
    Object amount,
    Object hash,
    Object symbol,
  );

  /// No description provided for @sufficientPlasma.
  ///
  /// In en, this message translates to:
  /// **'Sufficient Plasma'**
  String get sufficientPlasma;

  /// No description provided for @supply.
  ///
  /// In en, this message translates to:
  /// **'Supply'**
  String get supply;

  /// No description provided for @swap.
  ///
  /// In en, this message translates to:
  /// **'Swap'**
  String get swap;

  /// No description provided for @swapAddressNotInDefaultAddresses.
  ///
  /// In en, this message translates to:
  /// **'Swap address not in default addresses. Please add the address in the addresses list.'**
  String get swapAddressNotInDefaultAddresses;

  /// No description provided for @swapCompleted.
  ///
  /// In en, this message translates to:
  /// **'Swap completed.'**
  String get swapCompleted;

  /// No description provided for @swapCompletedFundsSoon.
  ///
  /// In en, this message translates to:
  /// **'Swap completed. You will receive the funds shortly.'**
  String get swapCompletedFundsSoon;

  /// No description provided for @swapDoesNotExist.
  ///
  /// In en, this message translates to:
  /// **'Swap does not exist'**
  String get swapDoesNotExist;

  /// Shows the remaining time before a swap expires.
  ///
  /// In en, this message translates to:
  /// **'The swap will expire in {duration}'**
  String swapExpiresIn(String duration);

  /// No description provided for @swapExpiresTooSoonForSafeSwap.
  ///
  /// In en, this message translates to:
  /// **'The swap will expire too soon for a safe swap.'**
  String get swapExpiresTooSoonForSafeSwap;

  /// No description provided for @swapHistoryFull.
  ///
  /// In en, this message translates to:
  /// **'Swap history is full'**
  String get swapHistoryFull;

  /// No description provided for @swapJoined.
  ///
  /// In en, this message translates to:
  /// **'Swap joined.'**
  String get swapJoined;

  /// No description provided for @swapReclaimBlockCreated.
  ///
  /// In en, this message translates to:
  /// **'Successfully created block for reclaiming swap funds.'**
  String get swapReclaimBlockCreated;

  /// No description provided for @swapSecret.
  ///
  /// In en, this message translates to:
  /// **'Swap secret'**
  String get swapSecret;

  /// No description provided for @swapSecretExceedsMaxSize.
  ///
  /// In en, this message translates to:
  /// **'The swap secret size exceeds the maximum allowed size.'**
  String get swapSecretExceedsMaxSize;

  /// No description provided for @swapStarted.
  ///
  /// In en, this message translates to:
  /// **'Swap started.'**
  String get swapStarted;

  /// No description provided for @swapUnsuccessful.
  ///
  /// In en, this message translates to:
  /// **'The swap was unsuccessful.'**
  String get swapUnsuccessful;

  /// No description provided for @swapUnsuccessfulWaitForExpiration.
  ///
  /// In en, this message translates to:
  /// **'The swap was unsuccessful.\nPlease wait for your deposit to expire to reclaim your funds.'**
  String get swapUnsuccessfulWaitForExpiration;

  /// No description provided for @swapping.
  ///
  /// In en, this message translates to:
  /// **'Swapping'**
  String get swapping;

  /// No description provided for @swaps.
  ///
  /// In en, this message translates to:
  /// **'Swaps'**
  String get swaps;

  /// No description provided for @switchOrLockToRenameActiveWallet.
  ///
  /// In en, this message translates to:
  /// **'Switch wallet or lock to rename active wallet'**
  String get switchOrLockToRenameActiveWallet;

  /// No description provided for @switchPillar.
  ///
  /// In en, this message translates to:
  /// **'Switch pillar'**
  String get switchPillar;

  /// No description provided for @switchWallet.
  ///
  /// In en, this message translates to:
  /// **'Switch wallet'**
  String get switchWallet;

  /// No description provided for @synced.
  ///
  /// In en, this message translates to:
  /// **'Synced'**
  String get synced;

  /// No description provided for @syncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing'**
  String get syncing;

  /// No description provided for @syriusCachePath.
  ///
  /// In en, this message translates to:
  /// **'Syrius cache path'**
  String get syriusCachePath;

  /// No description provided for @syriusGitBranchName.
  ///
  /// In en, this message translates to:
  /// **'Syrius git branch name'**
  String get syriusGitBranchName;

  /// No description provided for @syriusGitCommitDate.
  ///
  /// In en, this message translates to:
  /// **'Syrius git commit date'**
  String get syriusGitCommitDate;

  /// No description provided for @syriusGitCommitHash.
  ///
  /// In en, this message translates to:
  /// **'Syrius git commit hash'**
  String get syriusGitCommitHash;

  /// No description provided for @syriusGitCommitMessage.
  ///
  /// In en, this message translates to:
  /// **'Syrius git commit message'**
  String get syriusGitCommitMessage;

  /// No description provided for @syriusGitOriginUrl.
  ///
  /// In en, this message translates to:
  /// **'Syrius git origin url'**
  String get syriusGitOriginUrl;

  /// No description provided for @syriusVersionIsOut.
  ///
  /// In en, this message translates to:
  /// **'Syrius {version} is out'**
  String syriusVersionIsOut(String version);

  /// No description provided for @syriusWalletPath.
  ///
  /// In en, this message translates to:
  /// **'Syrius wallet path'**
  String get syriusWalletPath;

  /// No description provided for @syriusWalletType.
  ///
  /// In en, this message translates to:
  /// **'Syrius wallet type'**
  String get syriusWalletType;

  /// No description provided for @syriusWalletVersion.
  ///
  /// In en, this message translates to:
  /// **'Syrius wallet version'**
  String get syriusWalletVersion;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @tapToSelectFile.
  ///
  /// In en, this message translates to:
  /// **'Tap to select a file'**
  String get tapToSelectFile;

  /// No description provided for @textScaleChangeFailed.
  ///
  /// In en, this message translates to:
  /// **'Text scale change failed'**
  String get textScaleChangeFailed;

  /// No description provided for @textScaleChanged.
  ///
  /// In en, this message translates to:
  /// **'Text scale changed'**
  String get textScaleChanged;

  /// No description provided for @textScaleChangedDetails.
  ///
  /// In en, this message translates to:
  /// **'Text scale successfully changed to {scale}'**
  String textScaleChangedDetails(String scale);

  /// No description provided for @textScaling.
  ///
  /// In en, this message translates to:
  /// **'Text scaling'**
  String get textScaling;

  /// No description provided for @textSize.
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get textSize;

  /// No description provided for @thankYouForSupportingAccelerator.
  ///
  /// In en, this message translates to:
  /// **'Thank you for supporting the Accelerator'**
  String get thankYouForSupportingAccelerator;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @themeModeChangeFailed.
  ///
  /// In en, this message translates to:
  /// **'Theme mode change failed'**
  String get themeModeChangeFailed;

  /// No description provided for @themeModeChanged.
  ///
  /// In en, this message translates to:
  /// **'Theme mode changed'**
  String get themeModeChanged;

  /// No description provided for @themeModeChangedDetails.
  ///
  /// In en, this message translates to:
  /// **'Theme mode successfully changed to {mode}'**
  String themeModeChangedDetails(String mode);

  /// No description provided for @theyJoinWithinOrDepositComesBack.
  ///
  /// In en, this message translates to:
  /// **'They join within {window}, or your deposit comes back.'**
  String theyJoinWithinOrDepositComesBack(String window);

  /// No description provided for @theyJoinWithinWindow.
  ///
  /// In en, this message translates to:
  /// **'They join within {window}'**
  String theyJoinWithinWindow(String window);

  /// No description provided for @thisAddress.
  ///
  /// In en, this message translates to:
  /// **'This address'**
  String get thisAddress;

  /// No description provided for @thisComputer.
  ///
  /// In en, this message translates to:
  /// **'This computer'**
  String get thisComputer;

  /// Displays the word count of the newly generated wallet seed.
  ///
  /// In en, this message translates to:
  /// **'This is your {wordCount} words seed'**
  String thisIsYourWordsSeed(int wordCount);

  /// No description provided for @thisText.
  ///
  /// In en, this message translates to:
  /// **'this'**
  String get thisText;

  /// No description provided for @time.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get time;

  /// No description provided for @timestamp.
  ///
  /// In en, this message translates to:
  /// **'Timestamp'**
  String get timestamp;

  /// No description provided for @to.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get to;

  /// No description provided for @toCollect.
  ///
  /// In en, this message translates to:
  /// **'To collect'**
  String get toCollect;

  /// Error shown when a payment request references a token standard that is not held or recognized by the active account.
  ///
  /// In en, this message translates to:
  /// **'Token {tokenStandard} is not available in this account'**
  String tokenNotAvailableInAccount(String tokenStandard);

  /// No description provided for @toReceive.
  ///
  /// In en, this message translates to:
  /// **'To receive'**
  String get toReceive;

  /// No description provided for @toRecipient.
  ///
  /// In en, this message translates to:
  /// **'to {recipient}'**
  String toRecipient(String recipient);

  /// No description provided for @toReclaim.
  ///
  /// In en, this message translates to:
  /// **'To reclaim'**
  String get toReclaim;

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @token.
  ///
  /// In en, this message translates to:
  /// **'Token'**
  String get token;

  /// No description provided for @tokenAddedToFavorites.
  ///
  /// In en, this message translates to:
  /// **'{name} token has been added to favorites'**
  String tokenAddedToFavorites(Object name);

  /// No description provided for @tokenBalanceDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays information about ZTS tokens that you currently hold in your wallet'**
  String get tokenBalanceDescription;

  /// No description provided for @tokenBalanceTitle.
  ///
  /// In en, this message translates to:
  /// **'Token Balance'**
  String get tokenBalanceTitle;

  /// No description provided for @tokenBurnTooltip.
  ///
  /// In en, this message translates to:
  /// **'When enabled, any holder can burn tokens from their own balance. When disabled, only the token owner can burn.'**
  String get tokenBurnTooltip;

  /// No description provided for @tokenCreated.
  ///
  /// In en, this message translates to:
  /// **'Token created'**
  String get tokenCreated;

  /// No description provided for @tokenCreation.
  ///
  /// In en, this message translates to:
  /// **'ZNN Check'**
  String get tokenCreation;

  /// No description provided for @tokenDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get tokenDetails;

  /// No description provided for @tokenDomain.
  ///
  /// In en, this message translates to:
  /// **'Token Domain'**
  String get tokenDomain;

  /// No description provided for @tokenDomainCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Token domain cannot be empty'**
  String get tokenDomainCannotBeEmpty;

  /// Validation error shown when a token domain exceeds the protocol maximum length.
  ///
  /// In en, this message translates to:
  /// **'Token domain must be at most {maxLength} characters'**
  String tokenDomainMaxLength(int maxLength);

  /// No description provided for @tokenInFavorites.
  ///
  /// In en, this message translates to:
  /// **'This token is in your favorites.'**
  String get tokenInFavorites;

  /// No description provided for @tokenIssuanceAddressDescription.
  ///
  /// In en, this message translates to:
  /// **'This will be your issuance address'**
  String get tokenIssuanceAddressDescription;

  /// No description provided for @tokenMetrics.
  ///
  /// In en, this message translates to:
  /// **'Metrics'**
  String get tokenMetrics;

  /// No description provided for @tokenMintableBurnableOptions.
  ///
  /// In en, this message translates to:
  /// **'Mintable and Burnable Options'**
  String get tokenMintableBurnableOptions;

  /// No description provided for @tokenMintableBurnableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Mintable: {mintable}\nBurnable: {burnable}'**
  String tokenMintableBurnableSubtitle(Object burnable, Object mintable);

  /// No description provided for @tokenMintableTooltip.
  ///
  /// In en, this message translates to:
  /// **'Whether or not this token is mintable after creation'**
  String get tokenMintableTooltip;

  /// No description provided for @tokenName.
  ///
  /// In en, this message translates to:
  /// **'Token Name'**
  String get tokenName;

  /// No description provided for @tokenNameAllowedCharacters.
  ///
  /// In en, this message translates to:
  /// **'Token name must use letters and numbers, with optional single \'-\', \'.\', or \'_\' separators between them'**
  String get tokenNameAllowedCharacters;

  /// No description provided for @tokenNameCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Token name cannot be empty'**
  String get tokenNameCannotBeEmpty;

  /// Validation error shown when a token name exceeds the protocol maximum length.
  ///
  /// In en, this message translates to:
  /// **'Token name must be at most {maxLength} characters'**
  String tokenNameMaxLength(int maxLength);

  /// No description provided for @tokenNotInFavorites.
  ///
  /// In en, this message translates to:
  /// **'This token is not in your favorites.'**
  String get tokenNotInFavorites;

  /// No description provided for @tokenRemovedFromFavorites.
  ///
  /// In en, this message translates to:
  /// **'{name} token has been removed from favorites'**
  String tokenRemovedFromFavorites(Object name);

  /// No description provided for @tokenStandard.
  ///
  /// In en, this message translates to:
  /// **'Token standard'**
  String get tokenStandard;

  /// No description provided for @tokenStatusUtilityTooltip.
  ///
  /// In en, this message translates to:
  /// **'Token status: utility or non-utility (e.g. security token)'**
  String get tokenStatusUtilityTooltip;

  /// No description provided for @tokenSummary.
  ///
  /// In en, this message translates to:
  /// **'Token {name} with symbol {symbol} and ZTS {tokenStandard}'**
  String tokenSummary(Object name, Object symbol, Object tokenStandard);

  /// No description provided for @tokenSupplyOutOfMax.
  ///
  /// In en, this message translates to:
  /// **'{totalSupply} out of {maxSupply} {symbol}'**
  String tokenSupplyOutOfMax(
    Object maxSupply,
    Object symbol,
    Object totalSupply,
  );

  /// No description provided for @tokenSymbol.
  ///
  /// In en, this message translates to:
  /// **'Token Symbol'**
  String get tokenSymbol;

  /// Validation error shown when a token symbol matches a reserved protocol symbol.
  ///
  /// In en, this message translates to:
  /// **'Token symbol cannot be {symbols}'**
  String tokenSymbolCannotBe(String symbols);

  /// No description provided for @tokenSymbolCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Token symbol cannot be empty'**
  String get tokenSymbolCannotBeEmpty;

  /// Validation error shown when a token symbol exceeds the protocol maximum length.
  ///
  /// In en, this message translates to:
  /// **'Token symbol must be at most {maxLength} characters'**
  String tokenSymbolMaxLength(int maxLength);

  /// No description provided for @tokenSymbolUppercaseAlphanumericOnly.
  ///
  /// In en, this message translates to:
  /// **'Token symbol must contain only uppercase letters and numbers'**
  String get tokenSymbolUppercaseAlphanumericOnly;

  /// No description provided for @tokenTransactions.
  ///
  /// In en, this message translates to:
  /// **'Token Transactions'**
  String get tokenTransactions;

  /// No description provided for @tokenVerified.
  ///
  /// In en, this message translates to:
  /// **'This token is verified.'**
  String get tokenVerified;

  /// No description provided for @tokens.
  ///
  /// In en, this message translates to:
  /// **'Tokens'**
  String get tokens;

  /// No description provided for @tokensCardDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays a grid with all the ZTS tokens from the network, including ZTS tokens issued by you'**
  String get tokensCardDescription;

  /// No description provided for @topic.
  ///
  /// In en, this message translates to:
  /// **'Topic'**
  String get topic;

  /// No description provided for @total.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get total;

  /// No description provided for @totalDonationBudget.
  ///
  /// In en, this message translates to:
  /// **'Total donation budget'**
  String get totalDonationBudget;

  /// No description provided for @totalPhaseBudget.
  ///
  /// In en, this message translates to:
  /// **'Total phase budget'**
  String get totalPhaseBudget;

  /// No description provided for @totalProjectBudget.
  ///
  /// In en, this message translates to:
  /// **'Total project budget'**
  String get totalProjectBudget;

  /// No description provided for @totalSupply.
  ///
  /// In en, this message translates to:
  /// **'Total supply'**
  String get totalSupply;

  /// No description provided for @totalVotesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} votes in total'**
  String totalVotesCount(int count);

  /// No description provided for @transactionDetails.
  ///
  /// In en, this message translates to:
  /// **'Transaction details'**
  String get transactionDetails;

  /// No description provided for @transactionError.
  ///
  /// In en, this message translates to:
  /// **'Error while receiving transaction'**
  String get transactionError;

  /// No description provided for @transactionHashWithValue.
  ///
  /// In en, this message translates to:
  /// **'Transaction hash: {hash}'**
  String transactionHashWithValue(String hash);

  /// No description provided for @transactionReceivedOnAddress.
  ///
  /// In en, this message translates to:
  /// **'Transaction received on {address}'**
  String transactionReceivedOnAddress(String address);

  /// No description provided for @transactions.
  ///
  /// In en, this message translates to:
  /// **'Transactions'**
  String get transactions;

  /// No description provided for @transactionsDescription.
  ///
  /// In en, this message translates to:
  /// **'This card displays the total number of transactions settled in the last hour across the network'**
  String get transactionsDescription;

  /// No description provided for @transactionsLastHour.
  ///
  /// In en, this message translates to:
  /// **'transactions in the last hour'**
  String get transactionsLastHour;

  /// No description provided for @transfer.
  ///
  /// In en, this message translates to:
  /// **'Transfer'**
  String get transfer;

  /// No description provided for @transferDescription.
  ///
  /// In en, this message translates to:
  /// **'Redirects you to the Transfer tab where you can manage sending and receiving funds'**
  String get transferDescription;

  /// No description provided for @transferOwnership.
  ///
  /// In en, this message translates to:
  /// **'Transfer ownership'**
  String get transferOwnership;

  /// No description provided for @transferTokenOwnership.
  ///
  /// In en, this message translates to:
  /// **'Transfer token ownership'**
  String get transferTokenOwnership;

  /// No description provided for @transferredTokenOwnership.
  ///
  /// In en, this message translates to:
  /// **'Successfully transferred ownership of {name} token'**
  String transferredTokenOwnership(Object name);

  /// No description provided for @transferredTokenOwnershipToAddress.
  ///
  /// In en, this message translates to:
  /// **'Successfully transferred ownership of {name} token to address {address}'**
  String transferredTokenOwnershipToAddress(Object address, Object name);

  /// No description provided for @twelveOrTwentyFourWords.
  ///
  /// In en, this message translates to:
  /// **'12 or 24 words'**
  String get twelveOrTwentyFourWords;

  /// No description provided for @twoBlocksOnePerCoin.
  ///
  /// In en, this message translates to:
  /// **'Two blocks, one per coin'**
  String get twoBlocksOnePerCoin;

  /// No description provided for @type.
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get type;

  /// No description provided for @typeSeedOrDropWalletFile.
  ///
  /// In en, this message translates to:
  /// **'Type your seed, or drop a wallet file'**
  String get typeSeedOrDropWalletFile;

  /// No description provided for @typeSporkNameToConfirm.
  ///
  /// In en, this message translates to:
  /// **'Type \"{name}\" to confirm activating this spork from the selected address.'**
  String typeSporkNameToConfirm(String name);

  /// No description provided for @typed.
  ///
  /// In en, this message translates to:
  /// **'Typed'**
  String get typed;

  /// No description provided for @unableToAddDepositAddressToWallet.
  ///
  /// In en, this message translates to:
  /// **'Unable to add the deposit address to your wallet addresses. Generate additional addresses in Settings and try again.'**
  String get unableToAddDepositAddressToWallet;

  /// No description provided for @unableToRetrieveTokenInformation.
  ///
  /// In en, this message translates to:
  /// **'Unable to retrieve token information.'**
  String get unableToRetrieveTokenInformation;

  /// No description provided for @unableToVerifyDepositCreationTime.
  ///
  /// In en, this message translates to:
  /// **'Unable to verify the deposit creation time.'**
  String get unableToVerifyDepositCreationTime;

  /// No description provided for @unableToVerifySeedPhrase.
  ///
  /// In en, this message translates to:
  /// **'Unable to verify seed phrase.'**
  String get unableToVerifySeedPhrase;

  /// No description provided for @unavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get unavailable;

  /// No description provided for @uncheckToDisableAutoReceiver.
  ///
  /// In en, this message translates to:
  /// **'Uncheck to disable the auto-receiver and receive transactions manually'**
  String get uncheckToDisableAutoReceiver;

  /// No description provided for @uncollectedRewards.
  ///
  /// In en, this message translates to:
  /// **'Uncollected rewards'**
  String get uncollectedRewards;

  /// No description provided for @undelegate.
  ///
  /// In en, this message translates to:
  /// **'UNDELEGATE'**
  String get undelegate;

  /// No description provided for @unencryptedConnection.
  ///
  /// In en, this message translates to:
  /// **'Unencrypted connection'**
  String get unencryptedConnection;

  /// No description provided for @unknownAddress.
  ///
  /// In en, this message translates to:
  /// **'Unknown address'**
  String get unknownAddress;

  /// No description provided for @unlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get unlock;

  /// No description provided for @unlockFailed.
  ///
  /// In en, this message translates to:
  /// **'Unlock failed'**
  String get unlockFailed;

  /// No description provided for @unlockWithBiometrics.
  ///
  /// In en, this message translates to:
  /// **'Unlock with biometrics'**
  String get unlockWithBiometrics;

  /// No description provided for @unlockWithTouchId.
  ///
  /// In en, this message translates to:
  /// **'Unlock with Touch ID'**
  String get unlockWithTouchId;

  /// No description provided for @unlockWithWindowsHello.
  ///
  /// In en, this message translates to:
  /// **'Unlock with Windows Hello'**
  String get unlockWithWindowsHello;

  /// No description provided for @unlockYourSeedVault.
  ///
  /// In en, this message translates to:
  /// **'Unlock your Seed Vault'**
  String get unlockYourSeedVault;

  /// No description provided for @unlocked.
  ///
  /// In en, this message translates to:
  /// **'Unlocked'**
  String get unlocked;

  /// No description provided for @unlocks.
  ///
  /// In en, this message translates to:
  /// **'Unlocks'**
  String get unlocks;

  /// No description provided for @unlockYourSyriusWallet.
  ///
  /// In en, this message translates to:
  /// **'Unlock your Syrius wallet'**
  String get unlockYourSyriusWallet;

  /// No description provided for @unsuccessful.
  ///
  /// In en, this message translates to:
  /// **'Unsuccessful'**
  String get unsuccessful;

  /// No description provided for @unsupportedWalletFileType.
  ///
  /// In en, this message translates to:
  /// **'Unsupported wallet file type'**
  String get unsupportedWalletFileType;

  /// No description provided for @untilRevocationWindowOpens.
  ///
  /// In en, this message translates to:
  /// **'Until revocation window opens'**
  String get untilRevocationWindowOpens;

  /// No description provided for @update.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// No description provided for @updatePhase.
  ///
  /// In en, this message translates to:
  /// **'Update phase'**
  String get updatePhase;

  /// No description provided for @updatePillar.
  ///
  /// In en, this message translates to:
  /// **'Update Pillar'**
  String get updatePillar;

  /// No description provided for @updatePillarSettings.
  ///
  /// In en, this message translates to:
  /// **'Update Pillar settings'**
  String get updatePillarSettings;

  /// No description provided for @updateSharedZnndConfig.
  ///
  /// In en, this message translates to:
  /// **'Update shared znnd config?'**
  String get updateSharedZnndConfig;

  /// No description provided for @updatedAddressesAndSharesNextMomentum.
  ///
  /// In en, this message translates to:
  /// **'Your updated addresses and reward shares take effect on the next momentum.'**
  String get updatedAddressesAndSharesNextMomentum;

  /// No description provided for @updatingPhaseResetsVotes.
  ///
  /// In en, this message translates to:
  /// **'Updating this phase will reset all current votes'**
  String get updatingPhaseResetsVotes;

  /// No description provided for @uptime.
  ///
  /// In en, this message translates to:
  /// **'Uptime'**
  String get uptime;

  /// No description provided for @uriInvalid.
  ///
  /// In en, this message translates to:
  /// **'URI invalid'**
  String get uriInvalid;

  /// No description provided for @url.
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get url;

  /// No description provided for @usDateFormat.
  ///
  /// In en, this message translates to:
  /// **'MM/dd/yyyy'**
  String get usDateFormat;

  /// No description provided for @useBundledNode.
  ///
  /// In en, this message translates to:
  /// **'Use bundled node'**
  String get useBundledNode;

  /// No description provided for @useName.
  ///
  /// In en, this message translates to:
  /// **'Use {name}'**
  String useName(String name);

  /// No description provided for @useStrongPasswordRequirements.
  ///
  /// In en, this message translates to:
  /// **'Use a password that has at least 8 characters, one number, one uppercase letter, one lowercase letter and one symbol'**
  String get useStrongPasswordRequirements;

  /// No description provided for @useTwentyFourWordRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Use a 24-word recovery phrase'**
  String get useTwentyFourWordRecoveryPhrase;

  /// No description provided for @useZnnControllerDeploySentinel.
  ///
  /// In en, this message translates to:
  /// **'Use znn-controller to deploy your Sentinel node and check its status.'**
  String get useZnnControllerDeploySentinel;

  /// No description provided for @userCanceledQrScanning.
  ///
  /// In en, this message translates to:
  /// **'User canceled the QR scanning operation'**
  String get userCanceledQrScanning;

  /// No description provided for @userQrScanCanceled.
  ///
  /// In en, this message translates to:
  /// **'User QR scan canceled'**
  String get userQrScanCanceled;

  /// No description provided for @usuallyAboutSeconds.
  ///
  /// In en, this message translates to:
  /// **'usually about {seconds} s'**
  String usuallyAboutSeconds(int seconds);

  /// No description provided for @utility.
  ///
  /// In en, this message translates to:
  /// **'Utility'**
  String get utility;

  /// No description provided for @utilityToken.
  ///
  /// In en, this message translates to:
  /// **'Utility token'**
  String get utilityToken;

  /// No description provided for @valueCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Value can\'t be empty'**
  String get valueCannotBeEmpty;

  /// No description provided for @valueIsNull.
  ///
  /// In en, this message translates to:
  /// **'Value is null'**
  String get valueIsNull;

  /// No description provided for @valueMustBe.
  ///
  /// In en, this message translates to:
  /// **'Value must be {value}'**
  String valueMustBe(String value);

  /// No description provided for @valueMustBeBetween.
  ///
  /// In en, this message translates to:
  /// **'Value must be between {minValue} and {maxValue}'**
  String valueMustBeBetween(String minValue, String maxValue);

  /// No description provided for @valueMustBeZero.
  ///
  /// In en, this message translates to:
  /// **'Value must be 0'**
  String get valueMustBeZero;

  /// No description provided for @verify.
  ///
  /// In en, this message translates to:
  /// **'Verify'**
  String get verify;

  /// No description provided for @verifyASignature.
  ///
  /// In en, this message translates to:
  /// **'Verify a signature'**
  String get verifyASignature;

  /// No description provided for @verifyFile.
  ///
  /// In en, this message translates to:
  /// **'Verify file'**
  String get verifyFile;

  /// Warns the user to verify a token that is not in their favorites.
  ///
  /// In en, this message translates to:
  /// **'You are receiving a token that is not in your favorites. Please verify that the token standard is correct: {tokenStandard}'**
  String verifyNonFavoriteToken(String tokenStandard);

  /// No description provided for @verifyRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Verify Recovery Phrase'**
  String get verifyRecoveryPhrase;

  /// No description provided for @verifySignature.
  ///
  /// In en, this message translates to:
  /// **'Verify a signature'**
  String get verifySignature;

  /// No description provided for @versionIsOut.
  ///
  /// In en, this message translates to:
  /// **'{version} is out'**
  String versionIsOut(String version);

  /// No description provided for @via.
  ///
  /// In en, this message translates to:
  /// **'Via'**
  String get via;

  /// No description provided for @viewMyTokens.
  ///
  /// In en, this message translates to:
  /// **'View my Tokens'**
  String get viewMyTokens;

  /// No description provided for @viewOnExplorer.
  ///
  /// In en, this message translates to:
  /// **'View on explorer'**
  String get viewOnExplorer;

  /// No description provided for @viewPhases.
  ///
  /// In en, this message translates to:
  /// **'View phases'**
  String get viewPhases;

  /// No description provided for @viewPillar.
  ///
  /// In en, this message translates to:
  /// **'View pillar'**
  String get viewPillar;

  /// No description provided for @viewPillars.
  ///
  /// In en, this message translates to:
  /// **'View Pillars'**
  String get viewPillars;

  /// No description provided for @viewProjects.
  ///
  /// In en, this message translates to:
  /// **'View projects'**
  String get viewProjects;

  /// No description provided for @viewSentinels.
  ///
  /// In en, this message translates to:
  /// **'View Sentinels'**
  String get viewSentinels;

  /// No description provided for @viewSwapTutorial.
  ///
  /// In en, this message translates to:
  /// **'View swap tutorial'**
  String get viewSwapTutorial;

  /// No description provided for @visitDomain.
  ///
  /// In en, this message translates to:
  /// **'Visit {domain}'**
  String visitDomain(Object domain);

  /// No description provided for @voteAsPillar.
  ///
  /// In en, this message translates to:
  /// **'Vote as {pillarName}'**
  String voteAsPillar(Object pillarName);

  /// No description provided for @votes.
  ///
  /// In en, this message translates to:
  /// **'Votes'**
  String get votes;

  /// No description provided for @voting.
  ///
  /// In en, this message translates to:
  /// **'Voting'**
  String get voting;

  /// No description provided for @votingClosed.
  ///
  /// In en, this message translates to:
  /// **'Voting closed'**
  String get votingClosed;

  /// No description provided for @votingClosesIn.
  ///
  /// In en, this message translates to:
  /// **'Voting closes in {duration}'**
  String votingClosesIn(String duration);

  /// No description provided for @votingClosesInDaysHours.
  ///
  /// In en, this message translates to:
  /// **'Voting closes in {days} d {hours} h.'**
  String votingClosesInDaysHours(int days, int hours);

  /// No description provided for @votingClosesInHoursMinutes.
  ///
  /// In en, this message translates to:
  /// **'Voting closes in {hours} h {minutes} m.'**
  String votingClosesInHoursMinutes(int hours, int minutes);

  /// No description provided for @votingLabel.
  ///
  /// In en, this message translates to:
  /// **'Voting'**
  String get votingLabel;

  /// No description provided for @votingOpen.
  ///
  /// In en, this message translates to:
  /// **'Voting open'**
  String get votingOpen;

  /// No description provided for @votingResults.
  ///
  /// In en, this message translates to:
  /// **'Voting results'**
  String get votingResults;

  /// Explains when an incorrect swap deposit can be reclaimed.
  ///
  /// In en, this message translates to:
  /// **'If the token or the amount you are receiving is not what you have agreed upon, wait until your deposit expires to reclaim your funds.\nYour deposit will expire at {expirationDate}.'**
  String waitToReclaimIncorrectDeposit(String expirationDate);

  /// No description provided for @waiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get waiting;

  /// No description provided for @waitingForCounterpartyKeepRunning.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the counterparty. Please keep Syrius running.'**
  String get waitingForCounterpartyKeepRunning;

  /// No description provided for @waitingForCounterpartyKeepSyriusOpen.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the counterparty. Keep Syrius open.'**
  String get waitingForCounterpartyKeepSyriusOpen;

  /// No description provided for @waitingForCounterpartyToJoin.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the counterparty to join the swap.'**
  String get waitingForCounterpartyToJoin;

  /// No description provided for @waitingForDataFetching.
  ///
  /// In en, this message translates to:
  /// **'Waiting for data fetching'**
  String get waitingForDataFetching;

  /// No description provided for @waitingForEmbeddedNodeToStop.
  ///
  /// In en, this message translates to:
  /// **'Waiting for Embedded Node to stop'**
  String get waitingForEmbeddedNodeToStop;

  /// No description provided for @waitingForMomentum.
  ///
  /// In en, this message translates to:
  /// **'waiting for a momentum'**
  String get waitingForMomentum;

  /// No description provided for @waitingForNode.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the node'**
  String get waitingForNode;

  /// No description provided for @wallet.
  ///
  /// In en, this message translates to:
  /// **'Wallet'**
  String get wallet;

  /// No description provided for @walletAlreadyOnThisComputer.
  ///
  /// In en, this message translates to:
  /// **'This wallet is already on this computer ({walletName}).'**
  String walletAlreadyOnThisComputer(String walletName);

  /// No description provided for @walletAppearanceAndThemeSettings.
  ///
  /// In en, this message translates to:
  /// **'Wallet appearance and theme settings'**
  String get walletAppearanceAndThemeSettings;

  /// No description provided for @walletBackedUp.
  ///
  /// In en, this message translates to:
  /// **'Wallet Backed Up'**
  String get walletBackedUp;

  /// No description provided for @walletConnect.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect'**
  String get walletConnect;

  /// No description provided for @walletConnectLink.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect Link'**
  String get walletConnectLink;

  /// No description provided for @walletConnectLinkDetected.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect link detected'**
  String get walletConnectLinkDetected;

  /// No description provided for @walletConnectPairingDescription.
  ///
  /// In en, this message translates to:
  /// **'A pairing refers to the initial process of establishing a secure connection between a wallet and the dApp. Once the pairing is complete, a session is established, which allows the dApp to communicate with the wallet securely over the Internet'**
  String get walletConnectPairingDescription;

  /// No description provided for @walletConnectPairingList.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect Pairing List'**
  String get walletConnectPairingList;

  /// No description provided for @walletConnectSessionDescription.
  ///
  /// In en, this message translates to:
  /// **'A session refers to a live connection between a user\'s wallet and a dApp. A session allows the dApp to communicate with the wallet securely over the Internet'**
  String get walletConnectSessionDescription;

  /// No description provided for @walletConnectSessionsList.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect Sessions List'**
  String get walletConnectSessionsList;

  /// No description provided for @walletConnectUri.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect URI'**
  String get walletConnectUri;

  /// No description provided for @walletFileDoesNotExist.
  ///
  /// In en, this message translates to:
  /// **'Wallet file does not exist'**
  String get walletFileDoesNotExist;

  /// No description provided for @walletFileTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Wallet file is too large to be a valid keystore file'**
  String get walletFileTooLarge;

  /// No description provided for @walletName.
  ///
  /// In en, this message translates to:
  /// **'Wallet name'**
  String get walletName;

  /// No description provided for @walletNameAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'A wallet with that name already exists'**
  String get walletNameAlreadyExists;

  /// No description provided for @walletNameCannotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Wallet name cannot be empty'**
  String get walletNameCannotBeEmpty;

  /// No description provided for @walletNameInvalidCharacters.
  ///
  /// In en, this message translates to:
  /// **'Wallet name contains invalid characters'**
  String get walletNameInvalidCharacters;

  /// No description provided for @walletNotAutoLocked.
  ///
  /// In en, this message translates to:
  /// **'Your wallet will not be auto-locked while the swap is in progress.'**
  String get walletNotAutoLocked;

  /// No description provided for @walletNotIncludedInCloudBackups.
  ///
  /// In en, this message translates to:
  /// **'Your wallet is not included in iCloud or phone backups. You will be reminded to back up your recovery phrase before holding funds.'**
  String get walletNotIncludedInCloudBackups;

  /// No description provided for @walletNotUnlocked.
  ///
  /// In en, this message translates to:
  /// **'Wallet is not unlocked.'**
  String get walletNotUnlocked;

  /// No description provided for @walletOptions.
  ///
  /// In en, this message translates to:
  /// **'Wallet Options'**
  String get walletOptions;

  /// No description provided for @walletPathNotRegularFile.
  ///
  /// In en, this message translates to:
  /// **'Selected wallet path is not a regular file'**
  String get walletPathNotRegularFile;

  /// No description provided for @walletReadyBackUpAnytime.
  ///
  /// In en, this message translates to:
  /// **'Your wallet is ready · Back up anytime in Settings'**
  String get walletReadyBackUpAnytime;

  /// No description provided for @walletResetFailed.
  ///
  /// In en, this message translates to:
  /// **'Wallet reset failed'**
  String get walletResetFailed;

  /// No description provided for @wallets.
  ///
  /// In en, this message translates to:
  /// **'Wallets'**
  String get wallets;

  /// Displays the number of wallets stored on this device.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 wallet} other{{count} wallets}}'**
  String walletsCount(int count);

  /// No description provided for @walletSuccessfullyCreated.
  ///
  /// In en, this message translates to:
  /// **'The wallet has been successfully created'**
  String get walletSuccessfullyCreated;

  /// No description provided for @walletsOnThisComputer.
  ///
  /// In en, this message translates to:
  /// **'Wallets on this computer'**
  String get walletsOnThisComputer;

  /// No description provided for @webApp.
  ///
  /// In en, this message translates to:
  /// **'Web app'**
  String get webApp;

  /// No description provided for @webApps.
  ///
  /// In en, this message translates to:
  /// **'Web apps'**
  String get webApps;

  /// No description provided for @websites.
  ///
  /// In en, this message translates to:
  /// **'Websites'**
  String get websites;

  /// No description provided for @weight.
  ///
  /// In en, this message translates to:
  /// **'Weight'**
  String get weight;

  /// No description provided for @welcome.
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get welcome;

  /// No description provided for @welcomeBack.
  ///
  /// In en, this message translates to:
  /// **'Welcome Back'**
  String get welcomeBack;

  /// No description provided for @whatChanged.
  ///
  /// In en, this message translates to:
  /// **'What changed'**
  String get whatChanged;

  /// No description provided for @whereTheTokenIsDescribed.
  ///
  /// In en, this message translates to:
  /// **'Where the token is described.'**
  String get whereTheTokenIsDescribed;

  /// No description provided for @willSecurelyStoreSeedVault.
  ///
  /// In en, this message translates to:
  /// **'I will securely store the Seed Vault & Seed Vault Key'**
  String get willSecurelyStoreSeedVault;

  /// No description provided for @wipeAndResync.
  ///
  /// In en, this message translates to:
  /// **'Wipe & resync'**
  String get wipeAndResync;

  /// No description provided for @wipeChainDataAndResyncTitle.
  ///
  /// In en, this message translates to:
  /// **'Wipe Chain {chainId} data & resync'**
  String wipeChainDataAndResyncTitle(int chainId);

  /// No description provided for @wipeChainDataConfirmation.
  ///
  /// In en, this message translates to:
  /// **'This will stop the embedded node and delete only the chain sync databases (nom, consensus, network, log, network-private-key, LOCK) for Chain {chainId} inside:\n\n{dataPath}\n\nYour wallet files, app cache, config.json, genesis.json, and all other chains\' data will be preserved. The embedded node will then resync Chain {chainId} from genesis.'**
  String wipeChainDataConfirmation(int chainId, String dataPath);

  /// No description provided for @wipeChainSyncData.
  ///
  /// In en, this message translates to:
  /// **'Wipe Chain {chainId} sync data'**
  String wipeChainSyncData(int chainId);

  /// No description provided for @wipeData.
  ///
  /// In en, this message translates to:
  /// **'Wipe data'**
  String get wipeData;

  /// No description provided for @wipingChainDataAndResyncing.
  ///
  /// In en, this message translates to:
  /// **'Wiping Chain {chainId} data and resyncing…'**
  String wipingChainDataAndResyncing(int chainId);

  /// No description provided for @wipingChainSyncData.
  ///
  /// In en, this message translates to:
  /// **'Wiping Chain {chainId} sync data…'**
  String wipingChainSyncData(int chainId);

  /// No description provided for @withdraw.
  ///
  /// In en, this message translates to:
  /// **'Withdraw'**
  String get withdraw;

  /// No description provided for @withdrawQsr.
  ///
  /// In en, this message translates to:
  /// **'Withdraw QSR'**
  String get withdrawQsr;

  /// No description provided for @wordDoesNotMatchTryAgain.
  ///
  /// In en, this message translates to:
  /// **'That word does not match. Try again.'**
  String get wordDoesNotMatchTryAgain;

  /// Displays the 1-based position of a recovery phrase word.
  ///
  /// In en, this message translates to:
  /// **'Word {index}'**
  String wordNumber(int index);

  /// No description provided for @wordsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} words'**
  String wordsCount(int count);

  /// No description provided for @writeDownAndExportSeedSafely.
  ///
  /// In en, this message translates to:
  /// **'Please carefully write down your seed and export it to a safe location'**
  String get writeDownAndExportSeedSafely;

  /// No description provided for @writeDownOnPaperStoreOffline.
  ///
  /// In en, this message translates to:
  /// **'Write your words down on paper and keep them in a safe offline place.'**
  String get writeDownOnPaperStoreOffline;

  /// No description provided for @writeDownRecoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Write Down Recovery Phrase'**
  String get writeDownRecoveryPhrase;

  /// No description provided for @writeWordsOnPaperAndVerify.
  ///
  /// In en, this message translates to:
  /// **'Write your recovery words on paper and verify 3 words (~60s).'**
  String get writeWordsOnPaperAndVerify;

  /// No description provided for @writtenBySenderNotSyrius.
  ///
  /// In en, this message translates to:
  /// **'Written by the sender, not by Syrius.'**
  String get writtenBySenderNotSyrius;

  /// No description provided for @writtenDownMySeed.
  ///
  /// In en, this message translates to:
  /// **'I have written down my seed'**
  String get writtenDownMySeed;

  /// No description provided for @yearsAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} y ago'**
  String yearsAgo(int count);

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'yes'**
  String get yes;

  /// No description provided for @yesByOwner.
  ///
  /// In en, this message translates to:
  /// **'Yes, by owner'**
  String get yesByOwner;

  /// No description provided for @yesVotesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} Yes votes'**
  String yesVotesCount(int count);

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @you.
  ///
  /// In en, this message translates to:
  /// **'you'**
  String get you;

  /// No description provided for @youAreAllSet.
  ///
  /// In en, this message translates to:
  /// **'You\'re all set'**
  String get youAreAllSet;

  /// No description provided for @youAreReceiving.
  ///
  /// In en, this message translates to:
  /// **'You are receiving'**
  String get youAreReceiving;

  /// No description provided for @youAreSending.
  ///
  /// In en, this message translates to:
  /// **'You are sending'**
  String get youAreSending;

  /// No description provided for @youGotZappedHaveAGreatDay.
  ///
  /// In en, this message translates to:
  /// **'You got zapped. Have a great day, alien.'**
  String get youGotZappedHaveAGreatDay;

  /// No description provided for @youHaveDeposited.
  ///
  /// In en, this message translates to:
  /// **'You have deposited {coins} {kQsrCoinSymbol}'**
  String youHaveDeposited(Object coins, Object kQsrCoinSymbol);

  /// No description provided for @youHold.
  ///
  /// In en, this message translates to:
  /// **'You hold'**
  String get youHold;

  /// No description provided for @youReceive.
  ///
  /// In en, this message translates to:
  /// **'You receive'**
  String get youReceive;

  /// No description provided for @youSend.
  ///
  /// In en, this message translates to:
  /// **'You send'**
  String get youSend;

  /// No description provided for @yourAddress.
  ///
  /// In en, this message translates to:
  /// **'Your address'**
  String get yourAddress;

  /// No description provided for @yourAddresses.
  ///
  /// In en, this message translates to:
  /// **'Your addresses'**
  String get yourAddresses;

  /// No description provided for @yourDepositId.
  ///
  /// In en, this message translates to:
  /// **'Your deposit ID'**
  String get yourDepositId;

  /// No description provided for @yourDonationMatters.
  ///
  /// In en, this message translates to:
  /// **'Your donation matters'**
  String get yourDonationMatters;

  /// No description provided for @yourPillar.
  ///
  /// In en, this message translates to:
  /// **'Your pillar'**
  String get yourPillar;

  /// No description provided for @yourProjectOwnerAddress.
  ///
  /// In en, this message translates to:
  /// **'This will be your project owner address'**
  String get yourProjectOwnerAddress;

  /// No description provided for @yourSentinel.
  ///
  /// In en, this message translates to:
  /// **'Your sentinel'**
  String get yourSentinel;

  /// No description provided for @yourVote.
  ///
  /// In en, this message translates to:
  /// **'Your vote'**
  String get yourVote;

  /// No description provided for @yourWalletIsReady.
  ///
  /// In en, this message translates to:
  /// **'Your wallet is ready'**
  String get yourWalletIsReady;

  /// No description provided for @yours.
  ///
  /// In en, this message translates to:
  /// **'Yours'**
  String get yours;

  /// No description provided for @zap.
  ///
  /// In en, this message translates to:
  /// **'Zap'**
  String get zap;

  /// No description provided for @zapBack.
  ///
  /// In en, this message translates to:
  /// **'Zap back'**
  String get zapBack;

  /// No description provided for @zenonBitcoinTalk.
  ///
  /// In en, this message translates to:
  /// **'Zenon Bitcoin Talk'**
  String get zenonBitcoinTalk;

  /// No description provided for @zenonDiscord.
  ///
  /// In en, this message translates to:
  /// **'Zenon Discord'**
  String get zenonDiscord;

  /// No description provided for @zenonExplorer.
  ///
  /// In en, this message translates to:
  /// **'Zenon Explorer'**
  String get zenonExplorer;

  /// No description provided for @zenonGithub.
  ///
  /// In en, this message translates to:
  /// **'Zenon Github'**
  String get zenonGithub;

  /// No description provided for @zenonHub.
  ///
  /// In en, this message translates to:
  /// **'Zenon Hub'**
  String get zenonHub;

  /// No description provided for @zenonHubExplorer.
  ///
  /// In en, this message translates to:
  /// **'Zenon Hub Explorer'**
  String get zenonHubExplorer;

  /// No description provided for @zenonMainDataPath.
  ///
  /// In en, this message translates to:
  /// **'Zenon main data path'**
  String get zenonMainDataPath;

  /// No description provided for @zenonMedium.
  ///
  /// In en, this message translates to:
  /// **'Zenon Medium'**
  String get zenonMedium;

  /// No description provided for @zenonNetwork.
  ///
  /// In en, this message translates to:
  /// **'Zenon Network'**
  String get zenonNetwork;

  /// No description provided for @zenonNodeBuildVersion.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node build version'**
  String get zenonNodeBuildVersion;

  /// No description provided for @zenonNodeChainIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node chain identifier'**
  String get zenonNodeChainIdentifier;

  /// No description provided for @zenonNodeGitCommitHash.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node git commit hash'**
  String get zenonNodeGitCommitHash;

  /// No description provided for @zenonNodeKernelVersion.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node kernel version'**
  String get zenonNodeKernelVersion;

  /// No description provided for @zenonNodeNumberOfProcessors.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node number of processors'**
  String get zenonNodeNumberOfProcessors;

  /// No description provided for @zenonNodeOperatingSystem.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node operating system'**
  String get zenonNodeOperatingSystem;

  /// No description provided for @zenonNodePlatform.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node platform'**
  String get zenonNodePlatform;

  /// No description provided for @zenonNodePlatformVersion.
  ///
  /// In en, this message translates to:
  /// **'Zenon Node platform version'**
  String get zenonNodePlatformVersion;

  /// No description provided for @zenonOrgCommunity.
  ///
  /// In en, this message translates to:
  /// **'Zenon ORG Community'**
  String get zenonOrgCommunity;

  /// No description provided for @zenonOrgCommunityForum.
  ///
  /// In en, this message translates to:
  /// **'Zenon ORG Community Forum'**
  String get zenonOrgCommunityForum;

  /// No description provided for @zenonOrgCommunityWiki.
  ///
  /// In en, this message translates to:
  /// **'ZenonORG Community Wiki'**
  String get zenonOrgCommunityWiki;

  /// No description provided for @zenonReddit.
  ///
  /// In en, this message translates to:
  /// **'Zenon Reddit'**
  String get zenonReddit;

  /// No description provided for @zenonSdkVersion.
  ///
  /// In en, this message translates to:
  /// **'Zenon SDK version'**
  String get zenonSdkVersion;

  /// No description provided for @zenonTelegram.
  ///
  /// In en, this message translates to:
  /// **'Zenon Telegram'**
  String get zenonTelegram;

  /// No description provided for @zenonTools.
  ///
  /// In en, this message translates to:
  /// **'Zenon Tools'**
  String get zenonTools;

  /// No description provided for @zenonTransactions.
  ///
  /// In en, this message translates to:
  /// **'{zenon} transactions'**
  String zenonTransactions(Object zenon);

  /// No description provided for @zenonTwitter.
  ///
  /// In en, this message translates to:
  /// **'Zenon Twitter'**
  String get zenonTwitter;

  /// No description provided for @zenonWhitepaper.
  ///
  /// In en, this message translates to:
  /// **'Zenon Whitepaper'**
  String get zenonWhitepaper;

  /// No description provided for @zenonWiki.
  ///
  /// In en, this message translates to:
  /// **'Zenon Wiki'**
  String get zenonWiki;

  /// No description provided for @zenonYoutube.
  ///
  /// In en, this message translates to:
  /// **'Zenon Youtube'**
  String get zenonYoutube;

  /// No description provided for @znnAmount.
  ///
  /// In en, this message translates to:
  /// **'ZNN Amount'**
  String get znnAmount;

  /// No description provided for @znnAndQsrAtCoingeckoPrice.
  ///
  /// In en, this message translates to:
  /// **'ZNN and QSR at CoinGecko\'s price, asked once a minute while a value is on screen. Mainnet\'s price on every chain.'**
  String get znnAndQsrAtCoingeckoPrice;

  /// No description provided for @znnController.
  ///
  /// In en, this message translates to:
  /// **'znn-controller '**
  String get znnController;

  /// No description provided for @znnDonationSubmittedQsrFailed.
  ///
  /// In en, this message translates to:
  /// **'ZNN donation was submitted, but the QSR donation failed. Retry to submit only the remaining QSR donation.'**
  String get znnDonationSubmittedQsrFailed;

  /// No description provided for @ztsAnimation.
  ///
  /// In en, this message translates to:
  /// **'ZTS'**
  String get ztsAnimation;

  /// No description provided for @accountsToShare.
  ///
  /// In en, this message translates to:
  /// **'Accounts to share'**
  String get accountsToShare;

  /// No description provided for @osKeychainRestored.
  ///
  /// In en, this message translates to:
  /// **'OS keychain restored and session keys migrated.'**
  String get osKeychainRestored;

  /// No description provided for @osKeychainStillUnavailable.
  ///
  /// In en, this message translates to:
  /// **'OS keychain is still unavailable.'**
  String get osKeychainStillUnavailable;

  /// No description provided for @osKeychainUnavailable.
  ///
  /// In en, this message translates to:
  /// **'OS keychain unavailable'**
  String get osKeychainUnavailable;

  /// No description provided for @osKeychainCleanupPending.
  ///
  /// In en, this message translates to:
  /// **'OS keychain cleanup pending'**
  String get osKeychainCleanupPending;

  /// No description provided for @osKeychainCleanupCompleted.
  ///
  /// In en, this message translates to:
  /// **'Pending OS keychain cleanup completed.'**
  String get osKeychainCleanupCompleted;

  /// No description provided for @osKeychainCleanupStillIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Pending OS keychain cleanup is still incomplete.'**
  String get osKeychainCleanupStillIncomplete;

  /// No description provided for @pendingWalletConnectKeychainCleanup.
  ///
  /// In en, this message translates to:
  /// **'Pending WalletConnect cleanup is still waiting to finish in the OS keychain.'**
  String get pendingWalletConnectKeychainCleanup;

  /// No description provided for @retryOsKeychain.
  ///
  /// In en, this message translates to:
  /// **'Retry OS Keychain'**
  String get retryOsKeychain;

  /// No description provided for @sessionKeysStoredUnencrypted.
  ///
  /// In en, this message translates to:
  /// **'WalletConnect session keys are stored unencrypted because OS secure storage is unavailable.'**
  String get sessionKeysStoredUnencrypted;

  /// No description provided for @ztsSearchDescription.
  ///
  /// In en, this message translates to:
  /// **'Coins and tokens can be searched by name - \"Zenon\" -, by symbol - \"ZNN\" -, and by token standard - \"zts1znnxxxxxxxxxxxxx9z4ulx\"'**
  String get ztsSearchDescription;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
