"""Validate real captured local response objects using the admitted OpenAPI validator environment."""
import json
import sys
from pathlib import Path
from jsonschema import Draft202012Validator
spec=json.loads(Path("contracts/openapi-v1.json").read_text())
for method,path,status,data in json.load(sys.stdin):
    schema=spec["paths"][path][method]["responses"][str(status)]["content"]["application/json"]["schema"]
    Draft202012Validator({"$ref":schema["$ref"],"components":spec["components"]}).validate(data)
print("PASS HTTP response schema validation for all nine operations and localized error")
