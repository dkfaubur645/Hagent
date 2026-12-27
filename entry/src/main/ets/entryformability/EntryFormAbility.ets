import { Want } from '@kit.AbilityKit';
import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { buildFormPayload, recordFormId, removeFormId } from '../platform/FormSync';

export default class EntryFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const rawId = want.parameters?.[formInfo.FormParam.IDENTITY_KEY];
    if (typeof rawId === 'string' && rawId.length > 0) {
      recordFormId(this.context, rawId);
    }
    const payload = buildFormPayload(this.context);
    return formBindingData.createFormBindingData(payload);
  }

  onUpdateForm(formId: string): void {
    const payload = buildFormPayload(this.context);
    const binding = formBindingData.createFormBindingData(payload);
    void formProvider.updateForm(formId, binding).catch((): void => {
      // Ignore stale widget update errors.
    });
  }

  onRemoveForm(formId: string): void {
    removeFormId(this.context, formId);
  }
}
