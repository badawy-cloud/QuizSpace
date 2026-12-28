// @vitest-environment jsdom
import React from 'react';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import FileProcessPageHeader from './FileProcessPageHeader';

afterEach(cleanup);

function renderHeader(overrides: Partial<React.ComponentProps<typeof FileProcessPageHeader>> = {}) {
  const props: React.ComponentProps<typeof FileProcessPageHeader> = {
    isAr: true,
    fileName: 'final-bank.pdf',
    mode: 'literal',
    onModeChange: vi.fn(),
    onBack: vi.fn(),
    onCancel: vi.fn(),
    isProcessing: false,
    result: null,
    onNewOperation: vi.fn(),
    aiNameLocked: false,
    onUnlockAiName: vi.fn(),
    ...overrides,
  };
  render(<FileProcessPageHeader {...props} />);
  return props;
}

describe('FileProcessPageHeader', () => {
  it('puts the file name at the top with the 3-hour deletion note, RTL', () => {
    renderHeader();
    const page = screen.getByTestId('file-process-page');
    expect(page.getAttribute('dir')).toBe('rtl');
    expect(screen.getByRole('heading', { name: 'final-bank.pdf' })).toBeTruthy();
    expect(screen.getByText(/بيتمسح نهائيًا بعد 3 ساعات/)).toBeTruthy();
  });

  it('names the chosen mode clearly and keeps the two doors separate', () => {
    const props = renderHeader({ mode: 'generate' });
    expect(screen.getAllByText('توليد أسئلة جديدة من شرح الملف').length).toBeGreaterThan(0);
    const radios = screen.getAllByRole('radio');
    expect(radios).toHaveLength(2);
    expect(radios[0].getAttribute('aria-checked')).toBe('false');
    expect(radios[1].getAttribute('aria-checked')).toBe('true');
    fireEvent.click(radios[0]);
    expect(props.onModeChange).toHaveBeenCalledWith('literal');
  });

  it('back and cancel are organised buttons that preserve the draft', () => {
    const props = renderHeader();
    fireEvent.click(screen.getByRole('button', { name: /رجوع للمصادر/ }));
    fireEvent.click(screen.getByRole('button', { name: /إلغاء — المسودة محفوظة/ }));
    expect(props.onBack).toHaveBeenCalledTimes(1);
    expect(props.onCancel).toHaveBeenCalledTimes(1);
  });

  it('shows a mode-honest result summary and a way to start again', () => {
    const props = renderHeader({
      mode: 'generate',
      result: { mode: 'generate', count: 10, fileName: 'lecture.pdf' },
      aiNameLocked: true,
    });
    expect(screen.getByText(/اتولّد 10 سؤال جديد من شرح «lecture\.pdf»/)).toBeTruthy();
    expect(screen.queryByRole('radio')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'عملية ملف جديدة' }));
    expect(props.onNewOperation).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('button', { name: /افتح حقل الاسم/ }));
    expect(props.onUnlockAiName).toHaveBeenCalledTimes(1);
  });

  it('says plainly when no file is chosen yet', () => {
    renderHeader({ fileName: '' });
    expect(screen.getByRole('heading', { name: 'لسه ما اخترتش ملف' })).toBeTruthy();
  });
});
