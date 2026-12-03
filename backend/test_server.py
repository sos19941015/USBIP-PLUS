import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import server


class ServerTests(unittest.TestCase):
    def test_status_only_exports_bound_devices(self):
        connected = [
            {"busid": "1-1", "identity": "1111|0001|", "name": "First", "bound": False},
            {"busid": "1-2", "identity": "2222|0002|", "name": "Second", "bound": True},
        ]
        with patch.object(server, "devices", return_value=connected), \
             patch.object(server, "configured_identities", return_value=["2222|0002|", "3333|0003|"]), \
             patch.object(server, "command", side_effect=[SimpleNamespace(stdout="active"),
                                                          SimpleNamespace(stdout="enabled")]):
            status = server.service_state()

        self.assertEqual(status["exports"], ["1-2 · Second"])
        self.assertEqual(status["offline"], ["3333|0003|"])

    def test_save_preserves_only_selected_offline_rules(self):
        with tempfile.TemporaryDirectory() as folder:
            config = Path(folder) / "usbip-autobind.conf"
            config.write_text("# rules\n413d|2104|\n045e|028e|000000000001\n")
            handler = server.Handler.__new__(server.Handler)
            handler.reply = lambda code, body: (code, body)
            with patch.object(server, "CONFIG", config), patch.object(server, "devices", return_value=[]):
                code, body = handler.save_devices({
                    "busids": [],
                    "keep_offline": ["045e|028e|000000000001"],
                })
                self.assertEqual(code, 200)
                self.assertTrue(body["ok"])
                self.assertIn("045e|028e|000000000001", config.read_text())
                self.assertNotIn("413d|2104|", config.read_text())

                before = config.read_text()
                with self.assertRaisesRegex(ValueError, "已變更"):
                    handler.save_devices({"busids": [], "keep_offline": ["9999|9999|"]})
                self.assertEqual(config.read_text(), before)


if __name__ == "__main__":
    unittest.main()
