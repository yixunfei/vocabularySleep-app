import argparse
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import download_remote_wordbooks as downloader
import verify_remote_wordbooks as verifier


def make_client():
    args = argparse.Namespace(endpoint='example.invalid', bucket='test',
                              region='us-east-1', user_agent='test', timeout=1,
                              retries=0, max_keys=1000)
    with patch.dict(os.environ, S3_ACCESS_KEY_ID='test', S3_SECRET_ACCESS_KEY='test'):
        return downloader.S3Downloader(args)


def listing(contents='', extra='<IsTruncated>false</IsTruncated>'):
    return ('<ListBucketResult xmlns="urn:test">' + contents + extra +
            '</ListBucketResult>').encode()


class ListingTests(unittest.TestCase):
    def test_namespace_and_entities(self):
        body = listing('<Contents><Key>wordbooks/a&amp;b.json</Key><Size>3</Size>'
                       '<ETag>&quot;opaque&quot;</ETag></Contents>')
        objects, token = downloader.parse_listing(body)
        self.assertEqual(objects[0], downloader.RemoteObject('wordbooks/a&b.json', 3, 'opaque', None))
        self.assertIsNone(token)

    def test_truncated_requires_token(self):
        with self.assertRaises(ValueError):
            downloader.parse_listing(listing(extra='<IsTruncated>true</IsTruncated>'))

    def test_non_listing_rejected(self):
        with self.assertRaises(ValueError):
            downloader.parse_listing(b'<Error><Code>Denied</Code></Error>')

    def test_pagination_and_duplicate_guard(self):
        client = make_client()
        first = listing('<Contents><Key>wordbooks/a.json</Key><Size>2</Size></Contents>',
                        '<IsTruncated>true</IsTruncated><NextContinuationToken>next</NextContinuationToken>')
        last = listing('<Contents><Key>wordbooks/b.json</Key><Size>2</Size></Contents>')
        with patch.object(client, 'request', side_effect=[first, last]) as request:
            self.assertEqual(len(client.list_objects('wordbooks/')), 2)
            self.assertEqual(request.call_args.args[2]['continuation-token'], 'next')
        with patch.object(client, 'request', side_effect=[first, first]):
            with self.assertRaises(ValueError):
                client.list_objects('wordbooks/')


class PathTests(unittest.TestCase):
    def test_multilingual_nested_path(self):
        result = downloader.safe_relative_path('wordbooks/nested/中日.json', 'wordbooks/')
        self.assertEqual(result.as_posix(), 'nested/中日.json')

    def test_traversal_devices_and_aliases_rejected(self):
        for relative in ('../x', 'a/../x', 'a/./x', '/x', 'C:/x', r'a\..\x',
                         'a:x', 'NUL.json', 'a/COM1.txt', 'a//x', 'x.', 'x ', 'a\x00b'):
            with self.subTest(relative=relative), self.assertRaises(ValueError):
                downloader.safe_relative_path('wordbooks/' + relative, 'wordbooks/')

    def test_outside_prefix_rejected(self):
        with self.assertRaises(ValueError):
            downloader.safe_relative_path('other/a.json', 'wordbooks/')

    def test_aws_encoding(self):
        self.assertEqual(downloader.aws_quote("a b!()'*.json"), 'a%20b%21%28%29%27%2A.json')


class DownloadTests(unittest.TestCase):
    def run_download(self, directory, body, size, existing=False):
        response = io.BytesIO(body)
        response.headers = {'Content-Length': str(size)}
        path = Path(directory) / 'word.json'
        if existing:
            path.write_bytes(b'preserve')
        remote = downloader.RemoteObject('wordbooks/word.json', size, None, None)
        with patch('urllib.request.urlopen', return_value=response):
            make_client().download(remote, path)
        return path

    def test_success_publishes_without_temp(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.run_download(directory, b'[]', 2)
            self.assertEqual(path.read_bytes(), b'[]')
            self.assertEqual(list(Path(directory).glob('*.part')), [])

    def test_incomplete_body_never_published(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(RuntimeError):
                self.run_download(directory, b'[', 2)
            self.assertEqual(list(Path(directory).iterdir()), [])

    def test_existing_destination_preserved(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(RuntimeError):
                self.run_download(directory, b'[]', 2, existing=True)
            self.assertEqual((Path(directory) / 'word.json').read_bytes(), b'preserve')
            self.assertEqual(list(Path(directory).glob('*.part')), [])

    def test_directory_marker_not_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            args = argparse.Namespace(root=root, manifest=None, prefix='wordbooks/',
                                      max_keys=1000, retries=0, timeout=1, list_only=False)
            with (patch.object(downloader, 'parse_args', return_value=args),
                  patch.object(downloader, 'S3Downloader') as factory,
                  patch('sys.stdout', new=io.StringIO())):
                factory.return_value.list_objects.return_value = [
                    downloader.RemoteObject('wordbooks/', 0, None, None)]
                self.assertEqual(downloader.main(), 0)
                factory.return_value.download.assert_not_called()
            self.assertEqual(json.loads((root / '_remote_wordbooks_failures.json').read_text()), [])


class VerificationTests(unittest.TestCase):
    def test_duplicate_json_keys_rejected(self):
        with self.assertRaises(ValueError):
            json.loads('{"word":"a","word":"b"}', object_pairs_hook=verifier.unique_object)

    def test_keeps_language_direction_for_human_review(self):
        data = {'schema_version': 'wordbook.v1',
                'book': {'source_language': 'en', 'target_language': 'ja'},
                'entries': [{'lemma': {'text': 'あ', 'language': 'ja'},
                             'glosses': [{'lang': 'en', 'text': 'ah'}]}]}
        result = verifier.inspect_document(data)
        self.assertEqual(result['lemma_languages'], {'ja': 1})
        self.assertEqual(result['book']['source_language'], 'en')
        self.assertEqual(result['content_review_status'], 'not_started')

    def test_size_failure_and_local_sha(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            path = root / 'a.json'
            path.write_bytes(b'[]')
            item = {'key': 'wordbooks/a.json', 'size': 2}
            result = verifier.inspect_file(root, item, 'wordbooks/')
            self.assertEqual(result['entry_count'], 0)
            self.assertEqual(len(result['sha256']), 64)
            with self.assertRaises(ValueError):
                verifier.inspect_file(root, {**item, 'size': 3}, 'wordbooks/')
            self.assertEqual(path.read_bytes(), b'[]')

    def test_unknown_container_rejected(self):
        with self.assertRaises(ValueError):
            verifier.inspect_document({'unknown': []})


if __name__ == '__main__':
    unittest.main()
