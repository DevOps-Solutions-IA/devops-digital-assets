import copy
import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from phasectl import load,validate
class GateTests(unittest.TestCase):
    def setUp(self):
        self.p=load("governance/PROJECT.json"); self.plan=load("governance/phase-contracts.json"); self.a=load("memory/ACTUAL.json")
    def test_valid(self): self.assertGreater(validate(self.p,self.plan,self.a),30)
    def test_money(self):
        self.a["decision"]="GO"
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_external(self):
        self.a["phase_states"]["F03"]="IN_PROGRESS"
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_skip(self):
        self.a["phase_states"]["F01"]="IN_PROGRESS"
        self.a["phase_states"]["F02"]="IN_PROGRESS"
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_remote_mode(self):
        self.p["execution_mode"]="REMOTE"
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_publication_scope(self):
        self.p["limits"]["remote_writes"]=True
        self.p["publication"]={"mode":"OWNER_AUTHORIZED_PHASE_BRANCH","repository":"DevOps-Solutions-IA/devops-digital-assets","ref":"refs/heads/main"}
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_duplicate_contract(self):
        self.plan["phases"][1]["contracts"][0]["id"]=self.plan["phases"][0]["contracts"][0]["id"]
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_checkpoint(self):
        self.a["last_checkpoint"]="README.md"
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
    def test_prod_flag(self):
        self.p["production_authorized"]=True
        with self.assertRaises(ValueError): validate(self.p,self.plan,self.a)
if __name__=="__main__": unittest.main()
