import { describe, expect, it } from 'vitest';
import {
  CREATE_METHODS,
  canonicalPathForCreateMethod,
  createMethodForLegacyMode,
  hasUnknownCreateSubRoute,
  resolveCreateMethod,
} from './createMethod';
import { resolveActiveTab } from './appRoute';

const sp = (q = '') => new URLSearchParams(q);
const at = (pathname: string, hash = '') => ({ pathname, hash });

describe('creation methods: one page per source', () => {
  it('enumerates every existing source as its own route', () => {
    expect(CREATE_METHODS.map((method) => canonicalPathForCreateMethod(method.slug))).toEqual([
      'create/extract-file',
      'create/generate-file',
      'create/extract-image',
      'create/generate-image',
      'create/text',
      'create/topic',
      'create/manual',
      'create/import',
    ]);
    expect(canonicalPathForCreateMethod(null)).toBe('create');
  });

  it('keeps extraction and generation as separate doors for file and image', () => {
    const bySlug = new Map(CREATE_METHODS.map((method) => [method.slug, method]));
    expect(bySlug.get('extract-file')?.extractionMode).toBe('literal');
    expect(bySlug.get('generate-file')?.extractionMode).toBe('generate');
    expect(bySlug.get('extract-image')?.extractionMode).toBe('literal');
    expect(bySlug.get('generate-image')?.extractionMode).toBe('generate');
    expect(bySlug.get('extract-file')?.sourceKind).toBe('file');
    expect(bySlug.get('generate-image')?.sourceKind).toBe('image');
    expect(bySlug.get('text')?.activeMode).toBe('paste');
    expect(bySlug.get('topic')?.activeMode).toBe('ai');
    expect(bySlug.get('manual')?.activeMode).toBe('manual');
  });

  it('resolves each method from clean, legacy, hash and query addresses', () => {
    for (const method of CREATE_METHODS) {
      expect(resolveCreateMethod(sp(), at(`/create/${method.slug}`))?.slug).toBe(method.slug);
      expect(resolveCreateMethod(sp(), at(`/dashboard/create/${method.slug}`))?.slug).toBe(method.slug);
      expect(resolveCreateMethod(sp(), at('/', `#/create/${method.slug}`))?.slug).toBe(method.slug);
      expect(resolveCreateMethod(sp(), at('/', `#/dashboard/create/${method.slug}`))?.slug).toBe(method.slug);
      expect(resolveCreateMethod(sp(`method=${method.slug}`), at('/create'))?.slug).toBe(method.slug);
      expect(resolveActiveTab(sp(), at(`/create/${method.slug}`))).toBe('create');
    }
  });

  it('the chooser itself names no method', () => {
    expect(resolveCreateMethod(sp(), at('/create'))).toBeNull();
    expect(resolveCreateMethod(sp(), at('/dashboard/create'))).toBeNull();
    expect(resolveActiveTab(sp(), at('/create'))).toBe('create');
  });

  it('an unknown method sub-route is not-found, never the chooser in disguise', () => {
    expect(resolveCreateMethod(sp(), at('/create/nope'))).toBeNull();
    expect(hasUnknownCreateSubRoute(at('/create/nope'))).toBe(true);
    expect(resolveActiveTab(sp(), at('/create/nope'))).toBe('not-found');
    expect(resolveActiveTab(sp(), at('/dashboard/create/nope'))).toBe('not-found');
    expect(resolveActiveTab(sp(), at('/', '#/create/nope'))).toBe('not-found');
    expect(resolveActiveTab(sp('tab=create&method=nope'), at('/'))).toBe('not-found');
  });

  it('maps the legacy one-shot mode hints onto method pages', () => {
    expect(createMethodForLegacyMode('ocr')).toBe('generate-file');
    expect(createMethodForLegacyMode('paste')).toBe('text');
    expect(createMethodForLegacyMode('ai')).toBe('topic');
    expect(createMethodForLegacyMode('manual')).toBe('manual');
    expect(createMethodForLegacyMode('whatever')).toBeNull();
    expect(createMethodForLegacyMode(null)).toBeNull();
  });
});
