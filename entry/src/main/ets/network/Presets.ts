export interface ProviderPreset {
  name: string;
  address: string;
  models: string[];
}

// OpenAI Chat Completions endpoints. IDs are public API IDs, not display aliases.
export const PROVIDERS: ProviderPreset[] = [
  { name: 'DeepSeek', address: 'https://api.deepseek.com', models: ['deepseek-flash', 'deepseek-v4-pro'] },
  { name: '百炼（北京）', address: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    models: ['qwen-plus', 'qwen3.6-plus', 'kimi-k3.1-pro', 'kimi-k3'] },
  { name: '硅基流动', address: 'https://api.siliconflow.cn/v1',
    models: ['deepseek-ai/DeepSeek-V4-Flash', 'Pro/deepseek-ai/DeepSeek-V3.2'] },
  { name: 'OpenAI', address: 'https://api.openai.com/v1', models: ['gpt-4.1-mini', 'gpt-4.1'] },
  { name: 'OpenRouter', address: 'https://openrouter.ai/api/v1', models: ['openai/gpt-4.1-mini', 'openai/gpt-4.1'] },
  { name: '本地 Ollama', address: 'http://127.0.0.1:11434/v1', models: ['qwen2.5:7b', 'llama3.1:8b'] },
  { name: '自定义', address: '', models: [] }
];

export function providerIndex(address: string): number {
  const normalized = address.trim().replace(/\/$/, '');
  for (let index = 0; index < PROVIDERS.length - 1; index++) {
    if (normalized === PROVIDERS[index].address) return index;
  }
  if (normalized === 'https://api.deepseek.com/v1') return 0;
  return PROVIDERS.length - 1;
}

export function modelIndex(provider: number, model: string): number {
  const models = PROVIDERS[provider].models;
  const index = models.indexOf(model);
  return index < 0 ? models.length : index;
}

export interface PresetPick { address: string; model: string }

// Selecting the currently identified provider, or custom, leaves the draft intact.
export function pickProvider(provider: number, address: string, model: string): PresetPick {
  const preset = PROVIDERS[provider];
  if (preset.models.length === 0 || providerIndex(address) === provider) return { address: address, model: model };
  return { address: preset.address, model: preset.models[0] };
}

export function pickModel(provider: number, index: number, address: string, model: string): PresetPick {
  const preset = PROVIDERS[provider];
  if (index < 0 || index >= preset.models.length) return { address: address, model: model };
  return { address: address, model: preset.models[index] };
}
