"""Synthetic isolated fixtures exercise U01 closure; never mutate live journal."""
import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
import projectctl as pc

class U01GateTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=Path(self.tmp.name)
        pc.git(self.root,"init","-b","test")
        self.before={"phase_states":dict(pc.F02_PHASES),"contract_states":{f"B{i:02d}":"DOMAIN_LOCAL_PASS" for i in range(1,20)},"frontend_contract_states":{k:"NOT_STARTED" for k in pc.F02_CONTRACTS}}
        self.before["frontend_contract_states"]["U01"]="PARTIAL_LOCAL_PASS"
        self.after=copy.deepcopy(self.before);self.after["frontend_contract_states"]["U01"]="DOMAIN_LOCAL_PASS"
        self.previous={"state":self.before,"digest":"1"*64}
        pc.atomic_json(self.root/"apps/enterprise-web/app.json",{"example":True})
        self.candidate=self.commit("candidate")
        review={"candidate_sha":self.candidate,"reviewer":"/root/revision_u01","read_only":True,"external_certification":False,"result":"U01_PARTIAL_LOCAL_PASS_APT_FOR_D009_PUBLICATION","critical_local_findings_remaining":0}
        pc.atomic_json(self.root/"evidence/f02-002/review.json",review)
        pc.atomic_json(self.root/"evidence/f02-002/manifest.json",{"apps/enterprise-web/app.json":pc.file_digest(self.root/"apps/enterprise-web/app.json")})
        self.published=self.commit("published")
        owner={"schema":1,"decision":"D010","contract":"U01","scope":"U01_LOCAL_VISUAL_APPROVAL_ONLY","answer":"Aprobado. Queda completamente aprobado, así que continuemos","visual_approved":True,"candidate_sha":self.candidate,"published_checkpoint":self.published,"main":False,"production":False,"real_funds":False,"f03":False,"f04":False}
        pc.atomic_json(self.root/pc.U01_OWNER,owner)
        self.gate_candidate=self.commit("gate candidate")
        gate={"schema":1,"result":"U01_LOCAL_GATE_PASS","journal_head":self.previous["digest"],"candidate_sha":self.candidate,"owner_sha256":pc.file_digest(self.root/pc.U01_OWNER),"checked_manifest":True,"checked_release":True,"critical_local_defects":0,"funds":False,"technical_gate_candidate":self.gate_candidate}
        review={"schema":1,"reviewer":"/root/revision_u01_gate","candidate_sha":self.gate_candidate,"result":"U01_LOCAL_GATE_PASS","read_only":True,"external_certification":False}
        pc.atomic_json(self.root/pc.U01_GATE,gate);pc.atomic_json(self.root/pc.U01_REVIEW,review)
        self.base=self.commit("proof")
    def tearDown(self): self.tmp.cleanup()
    def commit(self,msg):
        pc.git(self.root,"add",".")
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m",msg)
        return pc.git_text(self.root,"rev-parse","HEAD")
    def check(self,state=None,paths=None,previous=None):
        hashes={p:pc.file_digest(self.root/p) for p in (paths or pc.U01_REQUIRED)}
        with patch.object(pc,"U01_CANDIDATE",self.candidate),patch.object(pc,"U01_PUBLISHED",self.published):
            pc.u01_closure(self.root,previous or self.previous,state or self.after,self.base,hashes)
    def test_exact_proof(self): self.check()
    def test_missing_review(self):
        with self.assertRaises(pc.IntegrityError):self.check(paths=[pc.U01_OWNER,pc.U01_GATE])
    def test_stale(self):
        with self.assertRaises(pc.IntegrityError):self.check(previous={**self.previous,"digest":"0"*64})
    def test_uncommitted_tamper(self):
        r=pc.read_json(self.root/pc.U01_REVIEW);r["read_only"]=False;pc.atomic_json(self.root/pc.U01_REVIEW,r)
        with self.assertRaises(pc.IntegrityError):self.check()
    def test_implementation_drift(self):
        pc.atomic_json(self.root/"apps/enterprise-web/app.json",{"example":False})
        self.base=self.commit("unexpected delta")
        with self.assertRaises(pc.IntegrityError):self.check()
    def test_close_only_u01(self):
        bad=copy.deepcopy(self.after);bad["frontend_contract_states"]["U02"]="DOMAIN_LOCAL_PASS"
        with self.assertRaises(pc.IntegrityError):self.check(state=bad)
    def test_backend_immutable(self):
        bad=copy.deepcopy(self.after);bad["contract_states"]["B01"]="FAIL"
        with self.assertRaises(pc.IntegrityError):self.check(state=bad)
    def test_ordinary_close_rejected(self):
        with self.assertRaises(pc.IntegrityError):pc.ordinary_transition(self.before,self.after)
    def test_reclose_rejected(self):
        with self.assertRaises(pc.IntegrityError):pc.u01_transition(self.after,self.after)
