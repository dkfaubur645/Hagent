import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { applyAppearance, readAppearance } from '../platform/Appearance';
import { CONTINUATION_KEY, captureContinuationState, deliverContinuationWant } from '../platform/Continuation';
import { endBackgroundKeepalive, stopVoiceInput } from '../platform/ExtendedBridge';
import { clearPhoneInput, receivePhoneWant, stopSpeaking, unlistenPhoneInput } from '../platform/PhoneBridge';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  private mainWindow?: window.Window;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    receivePhoneWant(want);
    deliverContinuationWant(want.parameters);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    receivePhoneWant(want);
    deliverContinuationWant(want.parameters);
  }

  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    const state = captureContinuationState();
    if (!state) {
      return AbilityConstant.OnContinueResult.REJECT;
    }
    wantParam[CONTINUATION_KEY] = state;
    return AbilityConstant.OnContinueResult.AGREE;
  }

  onDestroy(): void {
    clearPhoneInput();
    stopSpeaking();
    endBackgroundKeepalive();
    void stopVoiceInput(true);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  private loadMainContent(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
      try {
        this.mainWindow = windowStage.getMainWindowSync();
        applyAppearance(this.context, readAppearance(this.context));
      } catch (err) {
        hilog.error(DOMAIN, 'Hagent', 'Failed to restore window appearance: %{public}s', JSON.stringify(err));
      }
      this.updateSystemBars();
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');
    this.loadMainContent(windowStage);
  }

  onWindowStageRestore(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageRestore');
    this.loadMainContent(windowStage);
  }

  onConfigurationUpdate(_newConfig: Configuration): void {
    this.updateSystemBars();
  }

  private updateSystemBars(): void {
    const mainWindow = this.mainWindow;
    if (!mainWindow || deviceInfo.deviceType !== 'phone') return;
    try {
      const manager = this.context.resourceManager;
      const background = this.hexColor(manager.getColorSync($r('app.color.theme_canvas').id));
      const foreground = this.hexColor(manager.getColorSync($r('app.color.theme_ink').id));
      mainWindow.setWindowBackgroundColor(background);
      mainWindow.setWindowSystemBarProperties({
        statusBarColor: background,
        navigationBarColor: background,
        statusBarContentColor: foreground,
        navigationBarContentColor: foreground
      }).catch(() => {
        hilog.warn(DOMAIN, 'Hagent', 'Failed to update system bars.');
      });
    } catch (_) {
      hilog.warn(DOMAIN, 'Hagent', 'Failed to update window colors.');
    }
  }

  private hexColor(color: number): string {
    return '#' + (color >>> 0).toString(16).padStart(8, '0');
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
    unlistenPhoneInput();
    stopSpeaking();
    this.mainWindow = undefined;
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    stopSpeaking();
    void stopVoiceInput(true);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
