import { describe, expect, it, vi } from 'vitest';
import {
  annotateAnswerEvidence,
  assessDirectExtraction,
  buildNormalizationPrompt,
  mergeEvidenceAnswers,
  normalizeQuestionsWithModel,
  normalizedIsBetter,
  parseCanonicalText,
  verifyAgainstSource,
} from './canonicalNormalize';

const CANONICAL = [
  'PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)',
  '1. What is an adult female rabbit called?',
  'a) Boiler',
  'b) Doe',
  'c) Kindle',
  'd) Queen',
  'Answer: b) Doe',
  '2. Which animal is a ruminant?',
  'a) Horse',
  'b) Cow',
  'c) Dog',
  'd) Cat',
  'PART 2: TRUE & FALSE QUESTIONS',
  '1. Pack is the name for the group of dogs.',
  'Answer: True',
  'PART 3: SHORT NOTES QUESTIONS',
  '1. Enumerate factors affecting management?',
  'Model Answer: 1- Species. 2- Breed. 3- Individuality.',
].join('\n');

const SOURCE = [
  'Rabbit management. What is an adult female rabbit called? a- Boiler b- Doe c- Kindle d- Queen (Doe is bold)',
  'Which animal is a ruminant? a- Horse b- Cow c- Dog d- Cat',
  'Pack is the name for the group of dogs. TRUE',
  'Enumerate factors affecting management? 1- Species. 2- Breed. 3- Individuality.',
].join('\n');

describe('canonical format', () => {
  it('parses MCQ, TF and essay with section identity and answers only where stated', () => {
    const { rows } = parseCanonicalText(CANONICAL);
    expect(rows.map((row: any) => row.type)).toEqual(['mcq', 'mcq', 'tf', 'essay']);
    expect(rows[0].options).toEqual(['Boiler', 'Doe', 'Kindle', 'Queen']);
    expect(rows[0].correctAnswer).toBe('Doe');
    // No Answer line in the file: the row stays unanswered, never guessed.
    expect(rows[1].correctAnswer || '').toBe('');
    expect(rows[2].correctAnswer).toBe('True');
    expect(rows[3].options).toEqual([]);
    expect(rows[3].correctAnswer).toContain('Species');
    expect(rows.map((row: any) => row.paperSection)).toEqual(['mcq', 'mcq', 'tf', 'essay']);
  });

  it('prompt forbids inventing questions or answers', () => {
    const prompt = buildNormalizationPrompt('1. Q?');
    expect(prompt).toContain('Never invent a question, an option, or an answer');
    expect(prompt).toContain('never answer from your own knowledge');
    expect(prompt).toContain('PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)');
  });
});

describe('verification against the source', () => {
  it('confirms traceable rows and flags invented ones', () => {
    const { rows } = parseCanonicalText(CANONICAL);
    const invented = {
      number: 9, text: 'What is the capital of France in Europe?', type: 'mcq',
      options: ['Paris', 'Rome'], correctIndex: 0, correctAnswer: 'Paris',
    };
    const result = verifyAgainstSource([...rows, invented], SOURCE);
    expect(result.verified).toBe(4);
    expect(result.untraceable).toBe(1);
    expect(result.rows.at(-1).reviewRequired).toBe(true);
    expect(result.rows[0].reviewRequired).toBeFalsy();
  });
});

describe('gate', () => {
  it('does not normalize a clean direct parse', () => {
    const { rows } = parseCanonicalText(CANONICAL);
    const quality = assessDirectExtraction(rows.slice(0, 1), SOURCE);
    expect(quality.needsNormalization).toBe(false);
  });

  it('normalizes when answers are missing', () => {
    const rows = Array.from({ length: 10 }, (_, i) => ({
      number: i + 1, text: `Question ${i + 1}?`, type: 'mcq', options: ['a', 'b'], correctIndex: -1, correctAnswer: '',
    }));
    const quality = assessDirectExtraction(rows, SOURCE);
    expect(quality.needsNormalization).toBe(true);
    expect(quality.reasons).toContain('answers-missing');
  });

  it('accepts normalized rows only when measurably better and not invented', () => {
    const direct = assessDirectExtraction([], SOURCE);
    const { rows } = parseCanonicalText(CANONICAL);
    expect(normalizedIsBetter(direct, verifyAgainstSource(rows, SOURCE))).toBe(true);
    const invented = Array.from({ length: 5 }, (_, i) => ({
      number: i + 1, text: `Invented question about quantum physics ${i}?`, type: 'mcq',
      options: ['x', 'y'], correctIndex: 0, correctAnswer: 'x',
    }));
    expect(normalizedIsBetter(direct, verifyAgainstSource(invented, SOURCE))).toBe(false);
  });
});

describe('normalizeQuestionsWithModel (gateway queue, mocked)', () => {
  const gatewayEnv = { COSMO_CLIENT_TOKEN: 'client', COSMO_ASSISTANT_TOKEN: 'assistant' };
  // In-memory gateway: create -> claim -> reply -> poll, IDs echoed back.
  const fakeGateway = () => {
    const store = new Map<string, any>();
    return vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        const id = '11111111-1111-4111-8111-111111111111';
        store.set(id, { ...body, status: 'pending', reply: null });
        return json({ id, gateway_id: id, kind: body.kind, request_id: body.request_id, uid: body.user_ref, read_token: 'read-1', status: 'pending' }, 201);
      }
      if (path === '/v1/assistant/claim') return json({ id: body.id, status: 'claimed', claim_token: 'claim-1' });
      if (path === '/v1/assistant/reply') {
        const m = store.get(body.id); m.status = 'done'; m.reply = body.reply;
        return json({ id: body.id, status: 'done' });
      }
      const m = store.get(path.split('/').pop() ?? '');
      return json({ id: path.split('/').pop(), gateway_id: path.split('/').pop(), request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply });
    });
  };

  it('carries request_id + uid through the queue and returns on the same request', async () => {
    const fetchFn = fakeGateway();
    const result = await normalizeQuestionsWithModel(gatewayEnv, SOURCE, {
      uid: 'm-anonymous-uid',
      fetchFn: fetchFn as any,
      callModel: async () => ({ text: CANONICAL, provider: 'mock/model' }),
    });
    expect(result.rows).toHaveLength(4);
    expect(result.provider).toBe('mock/model');
    expect(result.verification.verified).toBe(4);
    const create = JSON.parse(fetchFn.mock.calls[0][1].body);
    expect(create.kind).toBe('extract-normalize');
    expect(create.user_ref).toBe('m-anonymous-uid');
    expect(create.request_id).toBeTruthy();
    // No account data in the envelope: only ids + the file chunk prompt.
    expect(create.message).not.toContain('@');
  });

  it('throws when the gateway is not configured, so callers fall back direct', async () => {
    await expect(normalizeQuestionsWithModel({}, SOURCE, {
      callModel: async () => ({ text: CANONICAL, provider: 'mock/model' }),
    })).rejects.toThrow(/not configured/);
  });
});


describe('answer evidence (bold/red marks survive normalization)', () => {
  const evidenceLines = [
    { text: 'PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)', bold: true },
    { text: '1. What is an adult female rabbit called?' },
    { text: 'a- Boiler   b- Doe', bold: false },
    { text: 'c- Kindle   d- Queen' },
    { text: '2. Which animal is a ruminant?' },
    { text: 'a- Horse   b- Cow' },
    { text: 'c- Dog   d- Cat' },
  ];
  // The bold option as its own line, the way the PDF line builder emits it.
  const boldOptionLines = [
    { text: 'PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)', bold: true },
    { text: '1. What is an adult female rabbit called?' },
    { text: 'a- Boiler' },
    { text: 'b- Doe', bold: true },
    { text: 'c- Kindle' },
    { text: 'd- Queen' },
    { text: '2. Which animal is a ruminant?' },
    { text: 'a- Horse' },
    { text: 'b- Cow' },
    { text: 'c- Dog' },
    { text: 'd- Cat' },
  ];

  it('annotates bold/red lines and the prompt explains the markers', () => {
    const annotated = annotateAnswerEvidence(boldOptionLines);
    expect(annotated).toContain('⟦BOLD⟧b- Doe⟦/BOLD⟧');
    const prompt = buildNormalizationPrompt(annotated);
    expect(prompt).toContain('⟦BOLD⟧');
    expect(prompt).toContain('that marked option IS the file');
    expect(prompt).toContain('Never copy the ⟦...⟧ markers');
    expect(evidenceLines.length).toBeGreaterThan(0);
  });

  it('merges the marked answer into a row the formatter left unanswered', () => {
    const rows = [
      { number: 1, paperSection: 'mcq', type: 'mcq', text: 'What is an adult female rabbit called?', options: ['Boiler', 'Doe', 'Kindle', 'Queen'], correctIndex: -1, correctAnswer: '', reviewRequired: true },
      { number: 2, paperSection: 'mcq', type: 'mcq', text: 'Which animal is a ruminant?', options: ['Horse', 'Cow', 'Dog', 'Cat'], correctIndex: -1, correctAnswer: '' },
    ];
    const merged = mergeEvidenceAnswers(rows, boldOptionLines);
    expect(merged.fromEvidence).toBe(1);
    expect(merged.rows[0].correctAnswer).toBe('Doe');
    expect(merged.rows[0].correctIndex).toBe(1);
    expect(merged.rows[0].reviewRequired).toBe(false);
    // No mark in the file for Q2: still unanswered, never invented.
    expect(merged.rows[1].correctAnswer).toBe('');
  });

  it('the file mark overrides a differing model answer', () => {
    const rows = [
      { number: 1, paperSection: 'mcq', type: 'mcq', text: 'What is an adult female rabbit called?', options: ['Boiler', 'Doe', 'Kindle', 'Queen'], correctIndex: 0, correctAnswer: 'Boiler' },
    ];
    const merged = mergeEvidenceAnswers(rows, boldOptionLines);
    expect(merged.rows[0].correctAnswer).toBe('Doe');
  });

  it('normalized rows that lose answers are never better than the direct parse', () => {
    const direct = assessDirectExtraction(
      [{ type: 'mcq', text: 'Q?', options: ['a', 'b'], correctIndex: 0, correctAnswer: 'a' }], SOURCE);
    const unanswered = Array.from({ length: 5 }, (_, i) => ({
      number: i + 1, text: `What is an adult female rabbit called ${i}?`, type: 'mcq',
      options: ['Boiler', 'Doe'], correctIndex: -1, correctAnswer: '',
    }));
    expect(normalizedIsBetter(direct, verifyAgainstSource(unanswered, SOURCE))).toBe(false);
  });
});
