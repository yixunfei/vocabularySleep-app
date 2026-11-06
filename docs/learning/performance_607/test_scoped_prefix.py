import importlib.util
from pathlib import Path
import unittest
from summarize_scoped_prefix import summarize

spec=importlib.util.spec_from_file_location('prefix_fixture',
    Path(__file__).resolve().parents[1]/'performance_606/test_summarize_prefix.py')
module=importlib.util.module_from_spec(spec)
# The fixture module imports its own sibling; provide the already loaded validator.
import sys
import summarize_scoped_prefix
sys.modules.setdefault('summarize_prefix',summarize_scoped_prefix.frames)
spec.loader.exec_module(module)


def fixture(scope):
    d=module.fixture();deferred=scope=='deferred'
    d.update(scope=scope,mode='word' if deferred else scope,wordbookId=1,
        query='' if deferred else 'a',scopeCount=1200)
    for s in d['samples']:
        s.update(referenceOffset=min(s['offset'],1199),bookLoaded=not deferred,
            mainWordCount=0 if deferred else 50000,retainedWords=None if deferred else 60)
    return d


class ScopedPrefixTests(unittest.TestCase):
    def test_deferred_and_filtered_scopes(self):
        self.assertIsNone(summarize(fixture('deferred'))['maxRetainedWords'])
        self.assertEqual(summarize(fixture('word'))['scopeCount'],1200)

    def test_unexpected_full_load_or_wrong_reference_rejected(self):
        for key,value in [('mainWordCount',50000),('bookLoaded',True),('retainedWords',0),('referenceOffset',1300)]:
            d=fixture('deferred');d['samples'][0][key]=value
            with self.assertRaises(AssertionError):summarize(d)

    def test_wrong_filter_rejected(self):
        d=fixture('word');d['query']='different'
        with self.assertRaises(AssertionError):summarize(d)


if __name__=='__main__':unittest.main()
