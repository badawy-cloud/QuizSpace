import unittest

from release_notes import build_notes, categorize


class ReleaseNotesTest(unittest.TestCase):
    def test_categories(self):
        self.assertTrue(categorize("وضع الأوفلاين").startswith("تحديث في: "))
        self.assertTrue(categorize("إضافة وضع الأوفلاين").startswith("إضافة: "))
        self.assertTrue(categorize("إصلاح ثغرة في الجلسات").startswith("تحديث أمني: "))
        self.assertTrue(categorize("Fix update download").startswith("إصلاح: "))

    def test_already_categorized_kept_once(self):
        self.assertEqual(categorize("- تحديث أمني: تحقق بخطوتين"), "تحديث أمني: تحقق بخطوتين")

    def test_build_notes_lists_actual_changes(self):
        notes = build_notes(["إضافة الأيقونات", "إصلاح التنزيل"])
        self.assertIn("- إضافة: الأيقونات", notes)
        self.assertIn("- إصلاح: التنزيل", notes)


if __name__ == "__main__":
    unittest.main()
