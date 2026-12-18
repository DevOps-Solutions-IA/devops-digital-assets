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
        self.state["phase_states"]=dict(pc.OPEN_PHASES)
        self.state["active_phase"]="F01"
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
    def close_fixture(self):
        owner={"schema":1,"decision":"D008","scope":"F01_LOCAL_CLOSED_ONLY",
               "answer":"Sí, autorizo cierre global local F01 y revisión separada",
               "separate_read_only_review":True,"publication_d006":True,
               "f02":False,"main":False,"production":False,"real_funds":False,"external_certification":False}
        pc.atomic_json(self.root/pc.CLOSE_OWNER,owner)
        pc.git(self.root,"add",".")
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m","synthetic reviewed candidate")
        candidate=pc.git_text(self.root,"rev-parse","HEAD")
        gate={"schema":1,"result":"LOCAL_GATE_PASS","journal_head":self.head["digest"],"contracts":19,"ratification":"D007",
              "funds":False,"f02":False,"main":False,"phase_release_scope":"F01_LOCAL_ONLY","technical_candidate":candidate,
              "owner_authorization_sha256":pc.file_digest(self.root/pc.CLOSE_OWNER),
              "checked_release":True,"checked_evidence_manifest":True,"checked_backup_restore":True,
              "checked_governance_regression":True,"checked_dependency_continuity":True,"critical_local_defects":0}
        review={"schema":1,"candidate_sha":candidate,"result":"F01_LOCAL_GATE_PASS","reviewer":"/root/revision_f01_gate","read_only":True,"external_certification":False}
        pc.atomic_json(self.root/pc.CLOSE_GATE,gate)
        pc.atomic_json(self.root/pc.CLOSE_REVIEW,review)
        pc.git(self.root,"add",pc.CLOSE_GATE,pc.CLOSE_REVIEW)
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m","synthetic separate review")
        self.base=pc.git_text(self.root,"rev-parse","HEAD")
        closed=copy.deepcopy(self.state);closed["phase_states"]=dict(pc.CLOSED_PHASES)
        return closed
    def close(self,state,paths=None,expected=None):
        return pc.append_event(self.root,expected or self.head["digest"],"synthetic","F01_CLOSE","synthetic closure",self.base,state,paths or sorted(pc.CLOSE_REQUIRED),close=True)
    def test_f01_closed_bootstrap_rejected_before_write(self):
        closed=copy.deepcopy(self.state);closed["phase_states"]=dict(pc.CLOSED_PHASES)
        with self.assertRaisesRegex(pc.IntegrityError,"F01 bootstrap cannot close"):
            pc.append_event(self.root,None,"test","BOOTSTRAP","synthetic",self.base,closed,["evidence/test.txt"],bootstrap=True)
        self.assertEqual(pc.verify_chain(self.root)["digest"],self.head["digest"])
    def test_f01_ordinary_record_cannot_close(self):
        closed=copy.deepcopy(self.state);closed["phase_states"]=dict(pc.CLOSED_PHASES)
        with self.assertRaises(pc.IntegrityError):self.record(state=closed)
    def test_f01_close_requires_committed_proofs(self):
        closed=copy.deepcopy(self.state);closed["phase_states"]=dict(pc.CLOSED_PHASES)
        with self.assertRaises(pc.IntegrityError):self.close(closed,["evidence/test.txt"])
    def test_f01_authorized_close_and_no_reopen(self):
        closed=self.close_fixture();event=self.close(closed)
        self.assertEqual(pc.verify_chain(self.root)["state"]["phase_states"],pc.CLOSED_PHASES)
        with self.assertRaises(pc.IntegrityError):self.record(expected=event["digest"],state=self.state)
        with self.assertRaises(pc.IntegrityError):self.close(closed,expected=event["digest"])
        with self.assertRaises(pc.IntegrityError):self.record(expected=event["digest"],state={**closed,"phase_states":dict(pc.CLOSED_PHASES,F02="IN_PROGRESS")})
    def test_f01_close_stale(self):
        closed=self.close_fixture()
        with self.assertRaises(pc.IntegrityError):self.close(closed,expected="0"*64)
    def test_f01_close_incomplete(self):
        closed=self.close_fixture();closed["contract_states"]["B19"]="PARTIAL_LOCAL_PASS"
        with self.assertRaises(pc.IntegrityError):self.close(closed)
    def test_f01_close_missing_separate_review(self):
        closed=self.close_fixture()
        with self.assertRaises(pc.IntegrityError):self.close(closed,[pc.CLOSE_OWNER,pc.CLOSE_GATE])
    def test_f01_close_uncommitted_review_tampering(self):
        closed=self.close_fixture()
        r=pc.read_json(self.root/pc.CLOSE_REVIEW);r["candidate_sha"]="0"*40;pc.atomic_json(self.root/pc.CLOSE_REVIEW,r)
        with self.assertRaises(pc.IntegrityError):self.close(closed)
    def test_f01_chain_rejects_ordinary_transition_even_with_rehashed_event(self):
        closed=self.close_fixture();event=self.close(closed)
        path=self.root/"memory/journal/00000002.json"
        event["kind"]="PROGRESS"
        event["digest"]=pc.digest(pc.canonical({k:v for k,v in event.items() if k!="digest"}))
        pc.atomic_json(path,event)
        with self.assertRaises(pc.IntegrityError):pc.verify_chain(self.root)
if __name__=="__main__":unittest.main()
