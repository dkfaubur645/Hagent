import { Turn } from '../core/Agent';

export function canRegenerate(turns: Turn[], index: number): boolean {
  return Number.isInteger(index) && index > 0 && index === turns.length - 1 &&
    turns[index].role === 'assistant' && turns[index].content.trim().length > 0 &&
    turns[index - 1].role === 'user' && turns[index - 1].content.trim().length > 0;
}

export function regenerationHistory(turns: Turn[], index: number): Turn[] {
  if (!canRegenerate(turns, index)) throw new Error('仅能重新生成最近一轮的正常回复');
  const history: Turn[] = [];
  for (let i = 0; i < index; i++) {
    const turn = turns[i];
    if (turn.role === 'user' || turn.role === 'assistant') {
      history.push({ role: turn.role, content: turn.content });
    }
  }
  return history;
}
