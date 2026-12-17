"""Synthetic examples only. These tests never contact a service."""
from io import StringIO
import unittest

from scripts.capacity_report import HEADER, report


def render(*rows):
    return report(StringIO(",".join(HEADER) + "\n" + "\n".join(rows)))


class TestCapacityReport(unittest.TestCase):
    def test_runs_and_deltas(self):
        text = render("C06,s1,290,11520,656,3,2,1,0,0.1,2,10",
                      "C06,s2,1,0,2,7,4,0,4,0.2,8,1",
                      "C02,s1,220,0,48,1,1,0,0,3,1,20")
        self.assertIn("仅合成样本", text)
        self.assertIn("| C06 | 2 | 8 (2/2) | 10 (2/2) | 0.3 | 10 | 6 | 1 | 4 |", text)
        self.assertIn("| C06 | workers | 292.8 | 291 | -1.8 |", text)
        self.assertIn("| C06 | do_requests | 656 | 658 | 2 |", text)
        self.assertIn("| C02 | do_messages | 0 | 0 | 0 |", text)
        self.assertIn("| C07 | workers | 585.6 | 未测 | 未测 |", text)

    def test_partial(self):
        text = render("C01,s1,2,0,0,2,2,0,1,1,1,", "C01,s2,,0,0,1,1,0,1,,,")
        self.assertIn("| C01 | 2 | 1 (1/2) | 未测 | 未测 | 3 | 3 | 0 | 2 |", text)
        self.assertIn("| C01 | workers | 228 | 未测 | 未测 |", text)
        self.assertIn("| C02 | 0 | 未测 | 未测 | 未测 |", text)

    def test_nearest_rank(self):
        rows = [f"C01,{n},0,0,0,0,0,0,0,0,{n},0" for n in range(20, 0, -1)]
        self.assertIn("| C01 | 20 | 19 (20/20) | 0 (20/20) |", render(*rows))

    def test_invalid(self):
        row = "C01,a,2,0,0,0,0,0,0,1,0,0"
        for invalid in (row, "C01", row.replace("C01", "C00"), row.replace(",a,", ",,"),
                        *(row.replace("a,2", "b," + v) for v in ("-1", "1.2", "NaN", "1e3"))):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                render(row, invalid)
        with self.assertRaises(ValueError):
            report(StringIO("other,columns"))
