import { describe, expect, it } from 'vitest';
import { QUIZ_CATEGORIES } from '../../worker/src/quizTaxonomy';
import { QUIZ_CATEGORY_LOOK, categoryLabel, orderCategories } from './quizCategories';

describe('quiz category display', () => {
  it('knows every category the classifier can assign', () => {
    for (const category of QUIZ_CATEGORIES) {
      expect(QUIZ_CATEGORY_LOOK[category], `missing display for ${category}`).toBeTruthy();
    }
    expect(Object.keys(QUIZ_CATEGORY_LOOK)).toHaveLength(QUIZ_CATEGORIES.length);
  });

  it('orders known subjects by the taxonomy and keeps unknown ones last', () => {
    expect(orderCategories(['الطب والصحة', 'شيء غريب', 'الرياضيات']))
      .toEqual(['الرياضيات', 'الطب والصحة', 'شيء غريب']);
  });

  it('labels the general bucket without pretending it is a subject', () => {
    expect(categoryLabel('عام', 'ar')).toBe('مجلد عام');
    expect(categoryLabel('عام', 'en')).toBe('General');
    expect(categoryLabel('الكيمياء', 'en')).toBe('Chemistry');
    expect(categoryLabel('تصنيف قديم', 'ar')).toBe('تصنيف قديم');
  });
});
