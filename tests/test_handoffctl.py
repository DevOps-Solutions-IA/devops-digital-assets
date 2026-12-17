import tempfile
import unittest
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from projectctl import git,git_text,IntegrityError
from handoffctl import check_scope
class ScopeTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.root=Path(self.tmp.name)
        (self.root/"src").mkdir();(self.root/"src/lib.rs").write_text("base")
        git(self.root,"init","-b","test");git(self.root,"add",".");git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m","base")
        self.a={"task_id":"test","contract_id":"B03","base_sha":git_text(self.root,"rev-parse","HEAD"),"allowed_paths":["src"],"acceptance":"synthetic","commands":["cargo test"]}
        (self.root/"src/lib.rs").write_text("modified")
    def tearDown(self):self.tmp.cleanup()
    def test_valid(self):self.assertEqual(set(check_scope(self.root,self.a)),{"src/lib.rs"})
    def test_escape(self):
        (self.root/"outside.txt").write_text("x")
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
    def test_forbidden_scope(self):
        self.a["allowed_paths"]=["memory","src"]
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
    def test_deletion(self):
        (self.root/"src/lib.rs").unlink()
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
    def test_staged(self):
        git(self.root,"add","src/lib.rs")
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
    def test_commit(self):
        git(self.root,"add","src/lib.rs");git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m","worker")
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
    def test_symlink(self):
        (self.root/"src/link").symlink_to(self.root/"src/lib.rs")
        with self.assertRaises(IntegrityError):check_scope(self.root,self.a)
if __name__=="__main__":unittest.main()
