-- رابط دفع فودافون كاش (طلب يوسف 2026-12-14)
--
-- يضيف عمودي رابط فودافون كاش لوجهات الدفع، بنفس نمط رابط إنستاباي:
-- vodafone_link لطلبات المتجر، وbilling_vodafone_link للاشتراكات
-- (قيم الفوترة تكسب لو اتملت، وقيم المتجر هي الاحتياطي).
-- القيم فاضية عمدًا: يوسف بيحط الرابط بنفسه بعد التشغيل، ومفيش أي
-- رابط أو رقم مكتوب في الكود. آمن للتشغيل أكتر من مرة.

ALTER TABLE public.reward_payment_settings
  ADD COLUMN IF NOT EXISTS vodafone_link TEXT;

ALTER TABLE public.reward_payment_settings
  ADD COLUMN IF NOT EXISTS billing_vodafone_link TEXT;

-- بعد التشغيل، حط الرابط (استبدل النص اللي بين القوسين بالرابط الحقيقي):
-- UPDATE public.reward_payment_settings
--   SET vodafone_link = '<رابط فودافون كاش هنا>',
--       billing_vodafone_link = '<نفس الرابط أو رابط تاني للاشتراكات>'
--   WHERE id = 'default';
