import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
import projectctl as pc
class MemoryTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=Path(self.tmp.name)
        for name in ("governance","memory/checkpoints","evidence"):
            (self.root/name).mkdir(parents=True)
        for name in ("governance/PROJECT.json","governance/phase-contracts.json"):
            (self.root/name).write_bytes((pc.ROOT/name).read_bytes())
        (self.root/"memory/checkpoints/test.json").write_text("{}")
        (self.root/"evidence/test.txt").write_text("synthetic")
        pc.git(self.root,"init","-b","test")
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","--allow-empty","-m","baseline")
        self.base=pc.git_text(self.root,"rev-parse","HEAD")
        self.state=pc.read_json(pc.ROOT/"memory/ACTUAL.json")
        self.state["last_checkpoint"]="memory/checkpoints/test.json"
        self.state["schema_version"]=2
        self.head=pc.append_event(self.root,None,"test","BOOTSTRAP","synthetic",self.base,self.state,["evidence/test.txt"],bootstrap=True)
    def tearDown(self): self.tmp.cleanup()
    def record(self,expected=None,state=None,paths=None):
        return pc.append_event(self.root,expected or self.head["digest"],"test","PROGRESS","synthetic",self.base,state or self.state,paths or ["evidence/test.txt"])
    def test_chain(self):
        event=self.record()
        self.assertEqual(pc.verify_chain(self.root)["digest"],event["digest"])
    def test_stale_writer(self):
        self.record()
        with self.assertRaises(pc.IntegrityError): self.record()
    def test_projection_drift(self):
        (self.root/"memory/ACTUAL.json").write_text("{}")
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
        self.assertEqual(pc.verify_chain(self.root,projection=False)["digest"],self.head["digest"])
    def test_recovery(self):
        (self.root/"memory/ACTUAL.json").write_text("{}")
        e=pc.append_event(self.root,self.head["digest"],"test","RECOVERY","restore",self.base,self.state,[],recover=True)
        self.assertEqual(pc.verify_chain(self.root)["digest"],e["digest"])
    def test_corruption(self):
        (self.root/"evidence/test.txt").write_text("altered")
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
    def test_event_tamper(self):
        p=self.root/"memory/journal/00000001.json";v=pc.read_json(p);v["reason"]="modified";pc.atomic_json(p,v)
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
    def test_gap(self):
        self.record();(self.root/"memory/journal/00000001.json").unlink()
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
    def test_external_open(self):
        a=copy.deepcopy(self.state);a["phase_states"]["F03"]="IN_PROGRESS"
        with self.assertRaises(ValueError): self.record(state=a)
    def test_contract_false_close(self):
        a=copy.deepcopy(self.state);a["contract_states"]["B01"]="CLOSED_PASS"
        with self.assertRaises(ValueError):self.record(state=a)
    def test_path_escape(self):
        with self.assertRaises(pc.IntegrityError):self.record(paths=["evidence/../governance/PROJECT.json"])
    def test_symlink(self):
        (self.root/"evidence/link").symlink_to(self.root/"evidence/test.txt")
        with self.assertRaises(pc.IntegrityError):self.record(paths=["evidence/link"])
    def test_duplicate_json(self):
        p=self.root/"bad.json";p.write_text('{"a":1,"a":2}')
        with self.assertRaises(pc.IntegrityError):pc.read_json(p)
    def test_invalid_baseline(self):
        with self.assertRaises(pc.IntegrityError):pc.append_event(self.root,self.head["digest"],"t","PROGRESS","x","bad",self.state,["evidence/test.txt"])
    def test_committed_prefix_cannot_disappear(self):
        self.record()
        pc.git(self.root,"add",".")
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m","anchor")
        (self.root/"memory/journal/00000002.json").unlink()
        pc.atomic_json(self.root/"memory/ACTUAL.json",self.state)
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
    def test_initial_overwrite(self):
        with self.assertRaises(pc.IntegrityError):pc.append_event(self.root,None,"t","BOOTSTRAP","x",self.base,self.state,["evidence/test.txt"],bootstrap=True)
if __name__=="__main__":unittest.main()
