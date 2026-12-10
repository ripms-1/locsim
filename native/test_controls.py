import importlib.util
from html.parser import HTMLParser
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('make_controls', Path(__file__).with_name('make_controls.py'))
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
class IDs(HTMLParser):
    def __init__(self): super().__init__(); self.ids=set()
    def handle_starttag(self, tag, attrs):
        self.ids.update(value for key,value in attrs if key=='id')
class NativeControlsTests(unittest.TestCase):
    def test_all_existing_controls_preserved(self):
        source=(ROOT/'page.html').read_text(); native=module.render(source)
        old,new=IDs(),IDs();old.feed(source);new.feed(native)
        self.assertEqual(old.ids,new.ids)
        for action in ('/go','/route/preview','/route','/pause','/resume','/seek','/saved','/routes','/scenario','/clear','/log/export','/log/mark','/devmode/reveal'):
            self.assertIn(action,native)
    def test_native_page_has_no_external_map_runtime(self):
        native=module.render((ROOT/'page.html').read_text())
        self.assertNotIn('<script src=',native)
        self.assertNotIn('nominatim',native)
        self.assertNotIn('L.',native.split('<script>')[-1])
        for callback in ('nativeWaypointDragged','nativeMapClicked','nativeSearchReply','nativeCenterChanged'):
            self.assertIn(callback,native)
if __name__=='__main__':unittest.main()
