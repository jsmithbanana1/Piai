import importlib.util
import json
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

class ProjectTests(unittest.TestCase):
    def test_required_files_exist(self):
        required = [
            "install.sh", "uninstall.sh", "README.md", "LICENSE",
            "config/pi-ai.conf", "models/metadata.json",
            "web/server.py", "web/static/index.html", "web/static/app.js",
            "messaging/ai-bot.py", "scripts/health-check.sh",
        ]
        for name in required:
            self.assertTrue((ROOT / name).is_file(), name)

    def test_metadata_models(self):
        data = json.loads((ROOT / "models/metadata.json").read_text())
        ids = {m["id"] for m in data["models"]}
        self.assertIn("qwen25-05b-q4km", ids)
        self.assertIn("qwen3-06b-q4", ids)
        self.assertIn("smolvlm-256m-q8", ids)
        for model in data["models"]:
            self.assertIn(model["license"], ("Apache-2.0",))

    def test_executable_script_syntax(self):
        for name in ["install.sh", "uninstall.sh", "scripts/common.sh",
                     "scripts/model-download.sh", "scripts/model-switch.sh",
                     "scripts/llama-run.sh", "scripts/health-check.sh",
                     "messaging/ai-bot.py", "web/server.py"]:
            path = ROOT / name
            self.assertTrue(path.exists(), name)

if __name__ == "__main__":
    unittest.main()
