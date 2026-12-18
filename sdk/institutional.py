# Generated from scripts/generate_institutional_contract.py; do not hand-edit.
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
    def health(self):
        return self._request('GET','/v1/health',None,None)
    def live(self):
        return self._request('GET','/v1/live',None,None)
    def requestQuote(self,body,key):
        return self._request('POST','/v1/quotes',body,key)
    def getQuote(self,quote_id):
        return self._request('GET','/v1/quotes/{quote_id}'.replace('{quote_id}',quote(str(quote_id),safe='')),None,None)
    def acceptQuote(self,quote_id,body):
        return self._request('POST','/v1/quotes/{quote_id}/accept'.replace('{quote_id}',quote(str(quote_id),safe='')),body,None)
    def approveQuote(self,quote_id,body,key):
        return self._request('POST','/v1/quotes/{quote_id}/approve'.replace('{quote_id}',quote(str(quote_id),safe='')),body,key)
    def getOrder(self,order_id):
        return self._request('GET','/v1/orders/{order_id}'.replace('{order_id}',quote(str(order_id),safe='')),None,None)
    def cancelOrder(self,order_id,body):
        return self._request('POST','/v1/orders/{order_id}/cancel'.replace('{order_id}',quote(str(order_id),safe='')),body,None)
    def orderEvents(self,after_id,limit):
        return self._request('GET','/v1/order-events'+ '?'+urlencode({'after_id':after_id,'limit':limit}),None,None)
    def bankWebhook(self,body):
        return self._request('POST','/v1/webhooks/bank',body,None)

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
