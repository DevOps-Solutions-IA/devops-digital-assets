"""Isolated synthetic U02 proof fixtures; no service or live journal mutation."""
import copy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
import projectctl as pc

class U02GateTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.root=Path(self.tmp.name)
        pc.git(self.root,"init","-b","test")
        pc.atomic_json(self.root/"base.json",{"base":True})
        self.start=self.commit("base")
        self.before={"phase_states":dict(pc.F02_PHASES),"contract_states":{f"B{i:02d}":"DOMAIN_LOCAL_PASS" for i in range(1,20)},"frontend_contract_states":{k:"NOT_STARTED" for k in pc.F02_CONTRACTS}}
        self.before["frontend_contract_states"]["U01"]="DOMAIN_LOCAL_PASS"
        self.after=copy.deepcopy(self.before);self.after["frontend_contract_states"]["U02"]="DOMAIN_LOCAL_PASS"
        self.previous={"state":self.before,"digest":"1"*64}
        pc.atomic_json(self.root/"apps/enterprise-web/identity.json",{"synthetic":True})
        results={"actual_postgres_migrations":20,"web_runtime_least_privilege":"PASS","hashed_handle_persistence_revocation":"PASS","dependency_locks_unchanged":True,"typescript_release":"PASS","rust_release":"PASS","clippy":"PASS","frontend_unit":19,"oidc_f01_affected_regression":1,"attempts":[{"attempt":"final","result":"PASS","browser_identity":6,"outage":1,"u01_regression":7}],"real_funds":False,"production":False,"external_certification":False}
        pc.atomic_json(self.root/pc.U02_RESULTS,results)
        self.candidate=self.commit("technical")
        manifest={p:pc.file_digest(self.root/p) for p in pc.git_text(self.root,"diff","--name-only",self.start,self.candidate).splitlines()}
        pc.atomic_json(self.root/pc.U02_MANIFEST,manifest)
        pc.atomic_json(self.root/pc.U02_REVIEW,{"schema":1,"reviewer":"/root/revision_u02","candidate_sha":self.candidate,"result":"U02_LOCAL_GATE_PASS","read_only":True,"external_certification":False,"critical_local_findings_remaining":0})
        self.gate_candidate=self.commit("local gate candidate")
        pc.atomic_json(self.root/pc.U02_GATE,{"schema":1,"result":"U02_LOCAL_GATE_PASS","journal_head":self.previous["digest"],"decision":"D009","technical_candidate":self.candidate,"gate_candidate":self.gate_candidate,"checked_manifest":True,"checked_release":True,"critical_local_defects":0,"funds":False,"main":False,"production":False,"external_certification":False})
        pc.atomic_json(self.root/pc.U02_GATE_REVIEW,{"schema":1,"reviewer":"/root/revision_u02_gate","candidate_sha":self.gate_candidate,"result":"U02_LOCAL_GATE_PASS","read_only":True,"external_certification":False})
        self.base=self.commit("reviewed proof")
    def tearDown(self):self.tmp.cleanup()
    def commit(self,msg):
        pc.git(self.root,"add",".")
        pc.git(self.root,"-c","user.name=Test","-c","user.email=test@example.invalid","commit","-m",msg)
        return pc.git_text(self.root,"rev-parse","HEAD")
    def check(self,state=None,previous=None,paths=None):
        hashes={p:pc.file_digest(self.root/p) for p in (paths or pc.U02_REQUIRED)}
        with patch.object(pc,"U02_BASE",self.start):
            pc.u02_closure(self.root,previous or self.previous,state or self.after,self.base,hashes)
    def test_exact_proof(self):self.check()
    def test_missing_gate_review(self):
        with self.assertRaises(pc.IntegrityError):self.check(paths=pc.U02_REQUIRED-{pc.U02_GATE_REVIEW})
    def test_stale(self):
        with self.assertRaises(pc.IntegrityError):self.check(previous={**self.previous,"digest":"0"*64})
    def test_earlier_contract_required(self):
        prev=copy.deepcopy(self.previous);prev["state"]["frontend_contract_states"]["U01"]="PARTIAL_LOCAL_PASS"
        with self.assertRaises(pc.IntegrityError):self.check(previous=prev)
    def test_next_contract_cannot_close(self):
        bad=copy.deepcopy(self.after);bad["frontend_contract_states"]["U03"]="DOMAIN_LOCAL_PASS"
        with self.assertRaises(pc.IntegrityError):self.check(state=bad)
    def test_f01_immutable(self):
        bad=copy.deepcopy(self.after);bad["contract_states"]["B19"]="FAIL"
        with self.assertRaises(pc.IntegrityError):self.check(state=bad)
    def test_tampered_proof(self):
        r=pc.read_json(self.root/pc.U02_GATE_REVIEW);r["read_only"]=False;pc.atomic_json(self.root/pc.U02_GATE_REVIEW,r)
        with self.assertRaises(pc.IntegrityError):self.check()
    def test_gate_candidate_delta(self):
        pc.atomic_json(self.root/"apps/enterprise-web/identity.json",{"synthetic":False})
        self.base=self.commit("unexpected unreviewed implementation delta")
        with self.assertRaises(pc.IntegrityError):self.check()
    def test_ordinary_close_rejected(self):
        with self.assertRaises(pc.IntegrityError):pc.ordinary_transition(self.before,self.after)
    def test_reclose_rejected(self):
        with self.assertRaises(pc.IntegrityError):pc.u02_transition(self.after,self.after)
