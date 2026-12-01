import tomllib
import unittest
from pathlib import Path


class VectorExampleConfigTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.config = tomllib.loads(Path("vector.example.toml").read_text())

    def test_only_cpu_memory_and_process_collectors_at_minute_interval(self):
        source = self.config["sources"]["host"]
        self.assertEqual(source["collectors"], ["cpu", "memory", "process"])
        self.assertEqual(source["scrape_interval_secs"], 60)

    def test_include_and_exclude_globs_are_demonstrated(self):
        filters = self.config["sources"]["host"]["process"]["processes"]
        self.assertEqual(filters["includes"], ["Safari", "Terminal", "com.apple.*"])
        self.assertEqual(filters["excludes"], ["*Helper*", "mds_stores"])

    def test_remote_write_and_cpu_memory_only_pipeline_are_present(self):
        sink = self.config["sinks"]["prometheus"]
        self.assertEqual(sink["type"], "prometheus_remote_write")
        self.assertIn("process_memory_usage", self.config["transforms"]["cpu_memory_only"]["condition"]["source"])
        self.assertIn("del(.tags.command)", self.config["transforms"]["minimal_process_labels"]["source"])


if __name__ == "__main__":
    unittest.main()
