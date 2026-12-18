"""Deterministic OpenAPI 3.1 and SDK generation for the local institutional API."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SCHEMAS={}
def obj(properties,required=None):
    return {"type":"object","additionalProperties":False,"required":list(properties) if required is None else required,"properties":properties}
def ref(name):return {"$ref":"#/components/schemas/"+name}
def string(pattern=None):
    return {"type":"string",**({"pattern":pattern} if pattern else {})}
ID=string("^[A-Za-z0-9_-]{1,128}$")
NUM=string("^(0|[1-9][0-9]{0,19})$")
OID=string("^[1-9][0-9]{0,18}$")
HASH=string("^[a-f0-9]{64}$")
BOOL={"type":"boolean"}
LAB={"const":"LAB_ONLY"}
SCHEMAS["Money"]=obj({"asset":{"enum":["USD","COP","USDC_ETHEREUM","USDT_ETHEREUM","USDT_TRON"]},"minor_units":NUM})
SCHEMAS["FiatPrincipal"]=obj({"asset":{"enum":["USD","COP"]},"minor_units":string("^[1-9][0-9]{0,19}$")})
SCHEMAS["QuoteRequest"]=obj({"principal":ref("FiatPrincipal"),"target_asset":{"enum":["USDC_ETHEREUM","USDT_ETHEREUM","USDT_TRON"]},"case_ref":ID,"wallet_ref":ID})
SCHEMAS["ClientQuote"]=obj({"quote_id":ID,"principal":ref("Money"),"delivery":ref("Money"),"fee":ref("Money"),"total":ref("Money"),"terms_hash":HASH,"expires_at":{"type":"integer","minimum":1},"wallet_ref":ID,"fee_bps":{"type":"integer","minimum":0,"maximum":10000}})
SCHEMAS["Terms"]=obj({"terms_hash":HASH})
SCHEMAS["AcceptResult"]=obj({"accepted":BOOL,"new":BOOL})
SCHEMAS["ApproveResult"]=obj({"order_id":OID})
SCHEMAS["Cancel"]=obj({"reason":{"enum":["CLIENT_REQUEST","QUOTE_EXPIRED"]}})
SCHEMAS["CancelResult"]=obj({"cancelled":BOOL,"new":BOOL})
SCHEMAS["Order"]=obj({"order_id":OID,"quote_id":ID,"principal_asset":string(),"principal_units":NUM,"delivery_asset":string(),"delivery_units":NUM,"fee_units":NUM,"total_units":NUM,"wallet_ref":ID,"terms_hash":HASH,"status":{"enum":["RETURNED_LAB","REVIEW_REQUIRED","COMPENSATED_LAB","CANCELLED","RECONCILED_LAB","SIMULATION_PENDING","AWAITING_WALLET_AND_FUNDING"]}})
SCHEMAS["Live"]=obj({"status":{"const":"alive"},"mode":LAB,"real_funds":{"const":False}})
SCHEMAS["Health"]=obj({"status":{"const":"ready"},"mode":LAB,"real_funds":{"const":False}})
SCHEMAS["BankWebhook"]=obj({"tenant":ID,"reference":ID,"event_id":ID,"sequence":{"type":"integer","minimum":1},"principal":ref("FiatPrincipal"),"observed_at":{"type":"integer","minimum":1},"status":{"enum":["PENDING","CONFIRMED","FAILED","REVERSED"]},"signature":string("^[A-Za-z0-9_-]{43}$")})
SCHEMAS["BankResult"]=obj({"recorded":BOOL,"mode":LAB})
SCHEMAS["ClientOrderEvent"]=obj({"event_id":OID,"order_id":OID,"type":{"const":"order.client_approved.v1"},"schema_version":{"const":1},"occurred_at":{"type":"integer","minimum":1}})
SCHEMAS["SignedEvent"]=obj({"payload":{"type":"string","contentMediaType":"application/json","contentSchema":ref("ClientOrderEvent")},"signature":string("^[A-Za-z0-9_-]{43}$")})
SCHEMAS["Events"]=obj({"events":{"type":"array","items":ref("SignedEvent"),"maxItems":100},"mode":LAB})
SCHEMAS["Error"]=obj({"code":{"enum":["INVALID_INPUT","UNAUTHENTICATED","FORBIDDEN","NOT_FOUND","METHOD_NOT_ALLOWED","CONFLICT","POLICY_REJECTED","RATE_LIMIT","UNAVAILABLE","PAYLOAD_TOO_LARGE"]},"message":string(),"language":{"enum":["es","en"]}})
ops=[
 ("GET","/v1/health","health",None,"Health",200,False,None,False,[]),
 ("GET","/v1/live","live",None,"Live",200,False,None,False,[]),
 ("POST","/v1/quotes","requestQuote","QuoteRequest","ClientQuote",201,True,None,True,[]),
 ("GET","/v1/quotes/{quote_id}","getQuote",None,"ClientQuote",200,True,"quote_id",False,[]),
 ("POST","/v1/quotes/{quote_id}/accept","acceptQuote","Terms","AcceptResult",200,True,"quote_id",False,[]),
 ("POST","/v1/quotes/{quote_id}/approve","approveQuote","Terms","ApproveResult",201,True,"quote_id",True,[]),
 ("GET","/v1/orders/{order_id}","getOrder",None,"Order",200,True,"order_id",False,[]),
 ("POST","/v1/orders/{order_id}/cancel","cancelOrder","Cancel","CancelResult",200,True,"order_id",False,[]),
 ("GET","/v1/order-events","orderEvents",None,"Events",200,True,None,False,["after_id","limit"]),
 ("POST","/v1/webhooks/bank","bankWebhook","BankWebhook","BankResult",200,False,None,False,[]),
]
def response(schema,desc):return {"description":desc,"headers":{"X-Request-ID":{"description":"Server-generated correlation ID","schema":{"type":"string","pattern":"^[a-f0-9]{32}$"}}},"content":{"application/json":{"schema":ref(schema)}}}
paths={}
for method,path,operation,req,res,success,auth,resource,idem,query in ops:
    operation_doc={"operationId":operation,"security":[{"bearerAuth":[]}] if auth else [],"parameters":[{"name":"Accept-Language","in":"header","schema":{"enum":["es","en"]}}],"responses":{str(success):response(res,"Successful laboratory response")}}
    for status,description in [(400,"Invalid request"),(401,"Authentication denied"),(403,"Access denied"),(404,"Not found"),(405,"Method denied"),(409,"Conflict"),(413,"Too large"),(422,"Policy rejected"),(429,"Rate limited"),(503,"Unavailable")]:
        operation_doc["responses"][str(status)]=response("Error",description)
    if resource:operation_doc["parameters"].append({"name":resource,"in":"path","required":True,"schema":OID if resource=="order_id" else ID})
    if idem:operation_doc["parameters"].append({"name":"Idempotency-Key","in":"header","required":True,"schema":ID})
    if req:operation_doc["requestBody"]={"required":True,"content":{"application/json":{"schema":ref(req)}}}
    for q in query:operation_doc["parameters"].append({"name":q,"in":"query","required":True,"schema":NUM if q=="after_id" else {"type":"integer","minimum":1,"maximum":100}})
    scopes={"requestQuote":"CLIENT_OPERATOR and recent MFA","getQuote":"CLIENT_OPERATOR or CLIENT_APPROVER","acceptQuote":"CLIENT_OPERATOR and recent MFA","approveQuote":"CLIENT_APPROVER and recent MFA, distinct operator","getOrder":"CLIENT_APPROVER and recent MFA","cancelOrder":"CLIENT_APPROVER and recent MFA","orderEvents":"CLIENT_APPROVER and recent MFA","health":"public loopback readiness including PostgreSQL schema","live":"public loopback process liveness independent of PostgreSQL","bankWebhook":"HMAC SHA-256 authenticated synthetic provider"}
    operation_doc["description"]=scopes[operation]+"."
    if operation=="bankWebhook":operation_doc["description"]+=" Signed body: HMAC-SHA256 over compact canonical DDA_SYNTHETIC_COBRE_V1 JSON with exact ordered keys schema,tenant,reference,event,sequence,asset,minor_units,observed_at,status; status PascalCase. URL-safe base64 without padding. Identical replay returns recorded=false; conflicting event 409; policy mismatch 422."
    if operation=="orderEvents":operation_doc["description"]+=" Minimal client projection of durable internal outbox, not the internal event envelope. Signed per tenant, polling cursor and identical replay; no external callback delivery asserted."
    if operation=="requestQuote":operation_doc["description"]+=" Exact idempotency key scoped by tenant and subject. Model refit, approved synthetic screening, and immutable RFQ. Replaying identical input returns the original quote, including original expiration."
    paths.setdefault(path,{})[method.lower()]=operation_doc
spec={"openapi":"3.1.0","info":{"title":"DEVOPS Digital Assets — institutional laboratory API","version":"0.4.0","description":"Local loopback only. Opaque PostgreSQL session from admitted OIDC broker. Signed bank webhook and tenant-specific signed outbox event feed. No funds or production credentials."},"servers":[{"url":"http://127.0.0.1:55492"}],"paths":paths,"components":{"securitySchemes":{"bearerAuth":{"type":"http","scheme":"bearer","bearerFormat":"opaque session UUID"}},"schemas":SCHEMAS}}
(ROOT/"contracts/openapi-v1.json").write_text(json.dumps(spec,indent=2)+"\n")
header='''# Generated from scripts/generate_institutional_contract.py; do not hand-edit.
import base64
import hashlib
import hmac
import http.client
import json
from urllib.parse import urlencode, quote

class ApiError(Exception):
    def __init__(self,status,body):
        self.status=status
        self.body=body
        super().__init__(body.get("code","UNAVAILABLE"))

class Client:
    def __init__(self, token=None, port=55492, language="en"):
        if language not in ("en","es") or not 1024<=port<=65535:
            raise ValueError("local SDK configuration")
        self.token=token
        self.port=port
        self.language=language
    def _request(self,method,path,body=None,key=None):
        headers={"Accept-Language":self.language}
        if self.token:headers["Authorization"]="Bearer "+self.token
        if key:headers["Idempotency-Key"]=key
        payload=None
        if body is not None:
            payload=json.dumps(body,allow_nan=False,separators=(",",":"))
            headers["Content-Type"]="application/json"
        conn=http.client.HTTPConnection("127.0.0.1",self.port,timeout=15)
        try:
            conn.request(method,path,body=payload,headers=headers)
            res=conn.getresponse()
            raw=res.read(1048577)
            if len(raw)>1048576:raise ValueError("oversized response")
            value=json.loads(raw)
            if not 200<=res.status<300:raise ApiError(res.status,value)
            return value
        finally:conn.close()
'''
for method,path,op,req,res,status,auth,resource,idem,query in ops:
    args=["self"]
    if resource:args.append(resource)
    if req:args.append("body")
    if idem:args.append("key")
    args.extend(query)
    path_expr=repr(path)
    if resource:path_expr=path_expr+".replace("+repr("{"+resource+"}")+",quote(str("+resource+"),safe=''))"
    if query:path_expr+="+ '?'+urlencode({"+",".join(repr(q)+":"+q for q in query)+"})"
    header+=f"    def {op}({','.join(args)}):\n        return self._request({method!r},{path_expr},{'body' if req else 'None'},{'key' if idem else 'None'})\n"
header+='''
def sign_bank_observation(observation,key):
    """Sign the synthetic bank observation; configured provider key only."""
    if len(key)!=32:raise ValueError("bank key")
    wire={"schema":"DDA_SYNTHETIC_COBRE_V1","tenant":observation["tenant"],
        "reference":observation["reference"],"event":observation["event_id"],
        "sequence":observation["sequence"],"asset":observation["principal"]["asset"],
        "minor_units":observation["principal"]["minor_units"],"observed_at":observation["observed_at"],
        "status":observation["status"].title()}
    payload=json.dumps(wire,separators=(",",":"),ensure_ascii=False).encode()
    signature=base64.urlsafe_b64encode(hmac.new(key,payload,hashlib.sha256).digest()).decode().rstrip("=")
    return {**observation,"signature":signature}

def verify_event(event,key):
    """Verify a tenant-specific 32-byte HMAC key and the exact signed payload."""
    try:
        if len(key)!=32 or set(event)!={"payload","signature"} or len(event["signature"])!=43:raise ValueError("event envelope")
        payload=event["payload"].encode()
        expected=hmac.new(key,payload,hashlib.sha256).digest()
        tag=base64.b64decode(event["signature"]+"=",altchars=b"-_",validate=True)
        if not hmac.compare_digest(tag,expected):raise ValueError("event signature")
        value=json.loads(payload)
        if set(value)!={"event_id","order_id","type","schema_version","occurred_at"} or value["schema_version"]!=1 or value["type"]!="order.client_approved.v1":raise ValueError("event schema")
        for k in ("event_id","order_id"):
            v=value[k]
            if not isinstance(v,str) or not v.isascii() or not v.isdigit() or not 1<=int(v)<=9223372036854775807 or str(int(v))!=v:raise ValueError("event id")
        if type(value["occurred_at"]) is not int or value["occurred_at"]<=0:raise ValueError("event time")
        return value
    except (TypeError,KeyError,AttributeError,ValueError) as e:
        raise ValueError("invalid signed event") from e
'''
(ROOT/"sdk/institutional.py").write_text(header)
