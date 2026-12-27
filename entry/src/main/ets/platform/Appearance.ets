import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'

export type AppearanceMode = 'system' | 'light' | 'dark'

const STORE_NAME = 'hagent_appearance'
const MODE_KEY = 'color_mode'

export function readAppearance(context: common.UIAbilityContext): AppearanceMode {
  const store = preferences.getPreferencesSync(context, { name: STORE_NAME })
  const mode = store.getSync(MODE_KEY, 'system')
  if (mode === 'light' || mode === 'dark') return mode
  return 'system'
}

export function applyAppearance(context: common.UIAbilityContext, mode: AppearanceMode): void {
  const colorMode = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
    mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT :
      ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
  context.getApplicationContext().setColorMode(colorMode)
}

export function saveAppearance(context: common.UIAbilityContext, mode: AppearanceMode): void {
  const store = preferences.getPreferencesSync(context, { name: STORE_NAME })
  const previous = readAppearance(context)
  applyAppearance(context, mode)
  try {
    store.putSync(MODE_KEY, mode)
    store.flushSync()
  } catch (_) {
    store.putSync(MODE_KEY, previous)
    applyAppearance(context, previous)
    throw new Error('Appearance preference could not be saved')
  }
}
