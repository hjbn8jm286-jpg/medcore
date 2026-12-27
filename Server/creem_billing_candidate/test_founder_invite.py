import unittest,sqlite3,hashlib,hmac,json,concurrent.futures,tempfile,os
from billing import Billing,BillingError
from hosted_founder_candidate import HostedFounder
class Provider:mode='test'
def f(db):return HostedFounder(db,'test','prod_f','test-only')
def signed(h,i,typ='checkout.completed',obj=None):
    obj=obj or {'id':f'ch_{i}','status':'completed','mode':'test','units':1,'product':'prod_f','customer':{'id':f'cust_{i}','email':f'buyer{i}@example.invalid'},'order':{'id':f'ord_{i}','mode':'test','product':'prod_f','type':'onetime','status':'paid','currency':'USD','amount':1499,'amount_paid':1499,'customer':f'cust_{i}','transaction':f'tran_{i}'}}
    raw=json.dumps({'id':f'evt_{i}','eventType':typ,'object':obj}).encode()
    h.ingest(raw,hmac.new(b'test-only',raw,hashlib.sha256).hexdigest())
class FounderTests(unittest.TestCase):
    def setUp(self):
        self.d=sqlite3.connect(':memory:',isolation_level=None);Billing(self.d,Provider(),{}).init();f(self.d).init();self.h=f(self.d)
    def issue(self,i):
        self.d.execute('BEGIN IMMEDIATE')
        try:r=self.h.issue(f'ord_{i}')
        except BaseException:self.d.rollback();raise
        else:self.d.commit();return r
    def claim(self,user,email,code):
        self.d.execute('BEGIN IMMEDIATE')
        try:self.h.claim(user,email,code)
        except BaseException:self.d.rollback();raise
        else:self.d.commit()
    def test_paid_and_binding(self):
        with self.assertRaises(BillingError):self.issue(0)
        signed(self.h,0);signed(self.h,0)
        self.assertEqual(self.h.sale_remaining(),24);self.assertEqual(self.h.remaining(),25)
        self.assertFalse(self.h.entitled('a'))
        email,code=self.issue(0);self.assertEqual(len(code),32);self.assertNotIn(code,str(self.d.execute('SELECT * FROM founder_paid').fetchall()))
        with self.assertRaises(BillingError):self.issue(0)
        with self.assertRaises(BillingError):self.claim('a','attacker@example.invalid',code)
        self.claim('a',email,code);self.claim('a',email,code)
        self.assertTrue(self.h.entitled('a'))
        with self.assertRaises(BillingError):self.claim('b',email,code)
        self.assertFalse(self.h.entitled('b'))
        signed(self.h,'refund','refund.created',{'mode':'test','status':'succeeded','transaction':{'mode':'test','id':'tran_0','status':'refunded'}})
        self.assertFalse(self.h.entitled('a'));self.assertEqual(self.h.remaining(),24)
        with self.assertRaises(BillingError):self.claim('a',email,code)
    def test_pending_and_partial_refunds(self):
        signed(self.h,0);email,code=self.issue(0);self.claim('a',email,code)
        signed(self.h,'pending','refund.created',{'mode':'test','status':'pending','transaction':{'mode':'test','id':'tran_0','status':'paid'}})
        signed(self.h,'partial','refund.created',{'mode':'test','status':'succeeded','refund_amount':100,'refund_currency':'USD','transaction':{'mode':'test','id':'tran_0','status':'paid','amount_paid':1499,'currency':'USD'}})
        self.assertTrue(self.h.entitled('a'))
        signed(self.h,'unrelated','refund.created',{'mode':'test','status':'succeeded','transaction':'tran_other'})
        self.assertTrue(self.h.entitled('a'))
    def test_duplicate_buyer_and_out_of_order_refund(self):
        signed(self.h,0);self.issue(0)
        self.d.execute("INSERT INTO founder_paid(mode,order_id,transaction_id,checkout_id,customer_id,buyer_email) VALUES('test','ord_duplicate','tran_duplicate','ch_duplicate','cust_dup','buyer0@example.invalid')")
        with self.assertRaises(BillingError):self.d.execute('BEGIN IMMEDIATE');self.h.issue('ord_duplicate')
        self.d.rollback();self.assertEqual(self.h.remaining(),24)
        signed(self.h,'early','refund.created',{'mode':'test','status':'succeeded','transaction':{'mode':'test','id':'tran_1','status':'refunded'}})
        signed(self.h,1)
        with self.assertRaises(BillingError):self.issue(1)
    def test_concurrent_cap(self):
        with tempfile.TemporaryDirectory() as td:
            path=os.path.join(td,'test.sqlite')
            d=sqlite3.connect(path,isolation_level=None);Billing(d,Provider(),{}).init();f(d).init()
            for i in range(30):signed(f(d),i)
            self.assertEqual(f(d).sale_remaining(),0);self.assertEqual(f(d).remaining(),25)
            d.close()
            def issue(i):
                d=sqlite3.connect(path,isolation_level=None,timeout=15)
                try:
                    d.execute('BEGIN IMMEDIATE')
                    try:r=f(d).issue(f'ord_{i}');d.commit();return r[1]
                    except BillingError:d.rollback();return None
                finally:d.close()
            with concurrent.futures.ThreadPoolExecutor(max_workers=12) as workers:c=list(workers.map(issue,range(30)))
            self.assertEqual(len(set(x for x in c if x)),25);self.assertEqual(c.count(None),5)
            d=sqlite3.connect(path);self.assertEqual(f(d).remaining(),0);d.close()
    def test_checkout_hold_reserves_seat(self):
        self.d.execute('BEGIN IMMEDIATE')
        self.h.reserve('acct-a','buyer-a@example.invalid')
        self.d.commit()
        self.assertEqual(self.h.sale_remaining(),24)
        self.d.execute('BEGIN IMMEDIATE')
        self.h.reserve('acct-a','buyer-a@example.invalid')
        self.d.commit()
        self.assertEqual(self.h.sale_remaining(),24)
        for i in range(24):
            self.d.execute('BEGIN IMMEDIATE')
            self.h.reserve(f'acct-{i}',f'hold{i}@example.invalid')
            self.d.commit()
        self.assertEqual(self.h.sale_remaining(),0)
        self.d.execute('BEGIN IMMEDIATE')
        with self.assertRaises(BillingError):
            self.h.reserve('acct-overflow','overflow@example.invalid')
        self.d.rollback()
if __name__=='__main__':unittest.main()
