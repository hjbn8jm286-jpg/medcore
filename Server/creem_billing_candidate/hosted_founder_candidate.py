"""Manual Founder invitation issuance after signed CREEM payment; no provider API."""
import hashlib,hmac,json,re,secrets,sqlite3,time
from billing import BillingError,need,ident,verify

SCHEMA = """
CREATE TABLE IF NOT EXISTS founder_paid(
 mode TEXT NOT NULL, order_id TEXT NOT NULL, transaction_id TEXT NOT NULL, checkout_id TEXT NOT NULL,
 customer_id TEXT NOT NULL, buyer_email TEXT NOT NULL, revoked INTEGER NOT NULL DEFAULT 0,
 code_hash TEXT UNIQUE, issued INTEGER, account TEXT,
 PRIMARY KEY(mode,order_id), UNIQUE(mode,transaction_id), UNIQUE(mode,checkout_id));
CREATE TABLE IF NOT EXISTS founder_events(mode TEXT NOT NULL,id TEXT NOT NULL,PRIMARY KEY(mode,id));
CREATE TABLE IF NOT EXISTS founder_revocations(mode TEXT NOT NULL,transaction_id TEXT NOT NULL,PRIMARY KEY(mode,transaction_id));
CREATE TABLE IF NOT EXISTS founder_holds(
 mode TEXT NOT NULL, account TEXT NOT NULL, email TEXT, expires INTEGER NOT NULL,
 PRIMARY KEY(mode,account));
"""
HOLD_SECONDS = 1800
def normalized_email(v):
    need(isinstance(v,str) and len(v)<=254 and bool(re.fullmatch(r'[^\s@]+@[^\s@]+',v)), 'missing signed customer email')
    return v.strip().casefold()
def code_digest(code):
    need(isinstance(code,str) and bool(re.fullmatch(r'[A-F0-9]{32}',code)), 'invalid invite')
    return hashlib.sha256(code.encode()).hexdigest()

class HostedFounder:
    def __init__(self,db,mode,product,secret):
        need(mode in ('test','prod'),'wrong mode')
        self.db,self.mode,self.product,self.secret=db,mode,product,secret
    def init(self):self.db.executescript(SCHEMA)
    def ingest(self,raw,sig):
        need(verify(raw,sig,self.secret),'invalid signature')
        e=json.loads(raw);eid=ident(e.get('id'),'evt');o=e.get('object');typ=e.get('eventType')
        need(isinstance(o,dict) and o.get('mode')==self.mode,'wrong mode')
        if self.db.execute('SELECT 1 FROM founder_events WHERE mode=? AND id=?',(self.mode,eid)).fetchone():return
        if typ=='checkout.completed':
            if ident(o.get('product'),'prod')!=self.product:return
            order=o.get('order') or {};customer=o.get('customer') or {}
            need(isinstance(order,dict) and isinstance(customer,dict),'missing checkout data')
            need(o.get('status')=='completed' and type(o.get('units')) is int and o['units']==1 and order.get('status')=='paid' and order.get('type')=='onetime','not a paid one-time checkout')
            need(order.get('mode')==self.mode and order.get('currency')=='USD' and order.get('amount')==1499 and type(order.get('amount_paid')) is int and order['amount_paid']>=1499 and not order.get('discount_amount'),'wrong amount')
            cust=ident(customer,'cust');need(ident(order.get('product'),'prod')==self.product and ident(order.get('customer'),'cust')==cust,'order mismatch')
            email=normalized_email(customer.get('email'))
            oid=ident(order.get('id'),'ord');tid=ident(order.get('transaction'),'tran');cid=ident(o.get('id'),'ch')
            # A normal API-intent sale is a separate fulfillment path; no duplicate grant.
            need(not self.db.execute('SELECT 1 FROM billing_intents WHERE mode=? AND plan=? AND (checkout=? OR id=?)',(self.mode,'founder',cid,o.get('request_id'))).fetchone(),'already bound to API intent')
            revoked=int(bool(self.db.execute('SELECT 1 FROM founder_revocations WHERE mode=? AND transaction_id=?',(self.mode,tid)).fetchone()))
            self.db.execute('INSERT OR IGNORE INTO founder_paid(mode,order_id,transaction_id,checkout_id,customer_id,buyer_email,revoked) VALUES(?,?,?,?,?,?,?)',(self.mode,oid,tid,cid,cust,email,revoked))
            r=self.db.execute('SELECT transaction_id,checkout_id,customer_id,buyer_email FROM founder_paid WHERE mode=? AND order_id=?',(self.mode,oid)).fetchone()
            need(r is not None and tuple(r)==(tid,cid,cust,email),'conflicting paid order')
            self.db.execute('DELETE FROM founder_holds WHERE mode=? AND email=?',(self.mode,email))
        elif typ in ('refund.created','dispute.created'):
            t=o.get('transaction') or {}
            # Shared refund events may belong to another product; do not block their handlers.
            if not isinstance(t,dict) or t.get('mode')!=self.mode:return
            try:tid=ident(t.get('id'),'tran')
            except BillingError:return
            if typ=='refund.created':
                if o.get('status')!='succeeded':return
                paid=t.get('amount_paid');refund=o.get('refund_amount');cumulative=t.get('refunded_amount')
                same_currency=isinstance(t.get('currency'),str) and t['currency']==o.get('refund_currency')
                full=type(paid) is int and paid>0 and same_currency and ((type(refund) is int and refund>=paid) or (type(cumulative) is int and cumulative>=paid))
                if t.get('status')!='refunded' and not full:return
            self.db.execute('INSERT OR IGNORE INTO founder_revocations VALUES(?,?)',(self.mode,tid))
            self.db.execute('UPDATE founder_paid SET revoked=1 WHERE mode=? AND transaction_id=?',(self.mode,tid))
        else:return
        self.db.execute('INSERT INTO founder_events VALUES(?,?)',(self.mode,eid))
    def remaining(self):
        used=self.db.execute('SELECT count(*) FROM founder_paid WHERE mode=? AND issued IS NOT NULL',(self.mode,)).fetchone()[0]
        prior=self.db.execute("SELECT count(*) FROM billing_intents WHERE mode=? AND plan='founder' AND state IN ('pending','complete')",(self.mode,)).fetchone()[0]
        return max(0,25-used-prior)
    def sale_remaining(self):
        # Issued seats stay consumed forever; signed paid orders also reserve a sale
        # slot once per email until the operator issues, refunds, or rejects them.
        paid_waiting=self.db.execute("""SELECT count(DISTINCT p.buyer_email) FROM founder_paid p
          WHERE p.mode=? AND p.revoked=0 AND p.issued IS NULL AND NOT EXISTS (
            SELECT 1 FROM founder_paid q WHERE q.mode=p.mode AND q.buyer_email=p.buyer_email
              AND q.revoked=0 AND q.issued IS NOT NULL)""",(self.mode,)).fetchone()[0]
        now=int(time.time())
        holds=self.db.execute("""SELECT count(*) FROM founder_holds h
          WHERE h.mode=? AND h.expires>? AND NOT EXISTS (
            SELECT 1 FROM founder_paid p WHERE p.mode=h.mode AND p.buyer_email=h.email
              AND p.revoked=0)""",(self.mode,now)).fetchone()[0]
        return max(0,self.remaining()-paid_waiting-holds)
    def reserve(self,account,email=None):
        need(self.db.in_transaction,'write transaction required')
        now=int(time.time())
        self.db.execute('DELETE FROM founder_holds WHERE mode=? AND expires<=?',(self.mode,now))
        held=self.db.execute('SELECT 1 FROM founder_holds WHERE mode=? AND account=? AND expires>?',(self.mode,account,now)).fetchone()
        if not held:
            need(self.sale_remaining()>0,'founder seats sold out')
        mail=normalized_email(email) if email else None
        self.db.execute('INSERT INTO founder_holds(mode,account,email,expires) VALUES(?,?,?,?) ON CONFLICT(mode,account) DO UPDATE SET email=excluded.email,expires=excluded.expires',(self.mode,account,mail,now+HOLD_SECONDS))
    def issue(self,order_id):
        # Seller-only command; caller must hold BEGIN IMMEDIATE. No automatic issuance.
        need(self.db.in_transaction,'write transaction required')
        oid=ident(order_id,'ord')
        r=self.db.execute('SELECT buyer_email,revoked,issued FROM founder_paid WHERE mode=? AND order_id=?',(self.mode,oid)).fetchone()
        need(r is not None and not r[1] and r[2] is None,'order not eligible or already issued')
        need(not self.db.execute('SELECT 1 FROM founder_paid WHERE mode=? AND buyer_email=? AND issued IS NOT NULL AND revoked=0',(self.mode,r[0])).fetchone(),'buyer already has an active invitation; review duplicate payment')
        need(self.remaining()>0,'all 25 invitations allocated; stop sales and review excess payments')
        code=secrets.token_hex(16).upper()
        c=self.db.execute('UPDATE founder_paid SET code_hash=?,issued=? WHERE mode=? AND order_id=? AND revoked=0 AND issued IS NULL',(code_digest(code),int(time.time()),self.mode,oid))
        need(c.rowcount==1,'order not eligible')
        return r[0],code
    def claim(self,user,email,code):
        need(self.db.in_transaction,'write transaction required')
        h=code_digest(code);email=normalized_email(email)
        r=self.db.execute('SELECT account,revoked,buyer_email FROM founder_paid WHERE mode=? AND code_hash=?',(self.mode,h)).fetchone()
        need(r is not None and not r[1] and r[0] in (None,user) and hmac.compare_digest(r[2],email),'invite invalid')
        c=self.db.execute('UPDATE founder_paid SET account=? WHERE mode=? AND code_hash=? AND revoked=0 AND (account IS NULL OR account=?)',(user,self.mode,h,user))
        need(c.rowcount==1,'invite invalid')
    def entitled(self,user):
        return bool(self.db.execute('SELECT 1 FROM founder_paid WHERE mode=? AND account=? AND revoked=0 AND issued IS NOT NULL',(self.mode,user)).fetchone())
