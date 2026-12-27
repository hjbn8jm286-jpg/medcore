"""Candidate Flask adapter for MedCore account.py. Opt-in; no production payment by default."""
import json
import os
from pathlib import Path
from flask import abort, jsonify, request, send_from_directory
from billing import Billing, BillingError, Creem, LIVE_PRODUCTS, verify, ident, safe_checkout_url
from hosted_claim_candidate import HostedClaim
from hosted_founder_candidate import HostedFounder
from hosted_subscription_candidate import HostedSubscription
from urllib.parse import urlsplit

def read_secret(name):
    filename=os.environ.get(name+"_FILE")
    if filename and os.environ.get(name): raise RuntimeError("ambiguous secret config")
    return Path(filename).read_text().strip() if filename else os.environ.get(name,"")

def register(app, db, transaction, current_account, limit, provider=None, webhook_secret=None, products=None, enabled=None):
    mode=os.getenv("MEDCORE_CREEM_MODE","test")
    provider=provider or Creem(read_secret("MEDCORE_CREEM_API_KEY"),mode)
    webhook_secret=webhook_secret if webhook_secret is not None else read_secret("MEDCORE_CREEM_WEBHOOK_SECRET")
    if products is None:
        if mode=="prod":
            products=dict(LIVE_PRODUCTS,jchat="prod_4NdcvQKY2fQGctpyysF7rO")
        else:
            products={p:os.getenv("MEDCORE_CREEM_TEST_"+p.upper(),"") for p in ("quarterly","annual","jchat","founder")}
            products={p:v for p,v in products.items() if v}
    enabled=enabled if enabled is not None else os.getenv("MEDCORE_CREEM_CHECKOUT_ENABLED")=="1"
    # Production separate from test; never accept live callbacks without credentials.
    configured=bool(webhook_secret and (getattr(provider,"key",None) or not isinstance(provider,Creem)) and products)
    gate_enabled=os.getenv("MEDCORE_CREEM_SYNC_GATE_ENABLED")=="1"
    hosted_enabled=os.getenv("MEDCORE_HOSTED_JCHAT_CLAIM_ENABLED")=="1" and bool(webhook_secret and products.get("jchat"))
    def hosted(): return HostedClaim(db(),provider.mode,products["jchat"],webhook_secret)
    founder_enabled=os.getenv("MEDCORE_HOSTED_FOUNDER_CLAIM_ENABLED")=="1" and bool(webhook_secret and products.get("founder"))
    def founder(): return HostedFounder(db(),provider.mode,products["founder"],webhook_secret)
    hosted_sub_plans=[p for p in ("quarterly","annual") if os.getenv("MEDCORE_HOSTED_"+p.upper()+"_CLAIM_ENABLED")=="1" and products.get(p) and webhook_secret]
    def hosted_sub(): return HostedSubscription(db(),provider.mode,{products[p]:{"quarterly":299,"annual":799}[p] for p in hosted_sub_plans},webhook_secret)
    hosted_links={}
    for p in (["jchat"] if hosted_enabled else [])+hosted_sub_plans+ (["founder"] if founder_enabled else []):
        val=os.getenv("MEDCORE_HOSTED_"+p.upper()+"_CHECKOUT_URL","")
        if not val:continue
        u=urlsplit(val);expected=("/test/payment/" if provider.mode=="test" else "/payment/")+products[p]
        if u.scheme=="https" and u.netloc in ("creem.io","www.creem.io") and u.path==expected and not u.query and not u.fragment:hosted_links[p]=val
    def access(uid):
        status=Billing(db(),provider,products).entitlement(uid)
        if hosted_enabled:status["jchat"]=status["jchat"] or hosted().entitled(uid)
        if hosted_sub_plans:
            actual=hosted_sub().entitlement(uid)
            if actual and status.get("plan")!="founder":
                product,until=actual;plan=next(p for p in hosted_sub_plans if products[p]==product)
                if not status.get("plus") or until>(status.get("paidThrough") or 0):status.update(plus=True,plan=plan,paidThrough=until,cloudSync=True)
        if founder_enabled:
            status["founderRemaining"]=founder().sale_remaining()
            status["founderInvitesRemaining"]=founder().remaining()
            if founder().entitled(uid):status.update(plus=True,plan="founder",paidThrough=None,cloudSync=True)
        if not gate_enabled:status["cloudSync"]=True
        return status
    with app.app_context():
        Billing(db(),provider,products).init()
        if hosted_enabled: hosted().init()
        if founder_enabled: founder().init()
        if hosted_sub_plans: hosted_sub().init()
        if gate_enabled:
            with transaction(): Billing(db(),provider,products).grandfather_existing()
    @app.before_request
    def guard_premium_writes():
        if not gate_enabled:return
        # Keep existing users and all reads/exports/deletion usable; new free users can study locally.
        path=request.path
        if (request.method=="POST" and path=="/v1/private-sync/push") or (request.method=="PUT" and path.startswith("/v1/private-library/")):
            if not access(current_account()["id"])["cloudSync"]:
                return jsonify(error="plus_required",purchaseUrl="https://getmedcore.com/zh/#pricing"),402
    @app.after_request
    def billing_no_store(resp):
        if request.path.startswith("/v1/billing/"):
            resp.headers["Cache-Control"]="no-store"
        return resp
    @app.get("/billing")
    def billing_page():
        response=send_from_directory(Path(__file__).resolve().parent,"checkout.html")
        response.headers["Cache-Control"]="no-store"
        response.headers["Content-Security-Policy"]="default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"
        response.headers["Referrer-Policy"]="no-referrer"
        response.headers["Permissions-Policy"]="camera=(), microphone=(), geolocation=()"
        response.headers["X-Frame-Options"]="DENY"
        response.headers["X-Robots-Tag"]="noindex, nofollow"
        return response
    @app.get("/billing.js")
    def billing_js():
        response=send_from_directory(Path(__file__).resolve().parent,"checkout.js")
        response.headers["Cache-Control"]="no-store"
        return response
    @app.get("/billing.css")
    def billing_css():
        return send_from_directory(Path(__file__).resolve().parent,"checkout.css")
    @app.post("/v1/billing/manage")
    def billing_manage():
        uid=current_account()["id"]
        if not configured:abort(503)
        limit("billing-manage:"+uid,5,60)
        row=db().execute("""SELECT s.customer FROM billing_subscriptions s JOIN billing_intents i ON s.intent=i.id
          WHERE i.account=? AND i.mode=? ORDER BY s.updated DESC LIMIT 1""",(uid,provider.mode)).fetchone()
        if not row and not (hosted_sub_plans and hosted_sub().entitlement(uid)):abort(404)
        # Official customer-owned portal login; no customers:write permission needed.
        # Customers authenticate directly with CREEM using their purchase email.
        return jsonify(portalUrl="https://creem.io/portal/login")
    @app.get("/v1/billing/status")
    def billing_status():
        uid=current_account()["id"]
        status=access(uid)
        status["jchatClaimEnabled"]=hosted_enabled
        status["founderClaimEnabled"]=founder_enabled
        status["hostedSubscriptionClaimEnabled"]=bool(hosted_sub_plans)
        status["hostedCheckoutPlans"]=list(hosted_links)
        return jsonify(**status,checkoutEnabled=bool(configured and enabled and os.getenv("MEDCORE_CREEM_PROVIDER_BLOCKED")!="1"),availablePlans=list(products))
    @app.post("/v1/billing/claim")
    def billing_claim():
        acc=current_account();uid=acc["id"]
        if not hosted_enabled and not hosted_sub_plans and not founder_enabled:abort(503)
        limit("billing-claim:"+uid,5,60)
        body=request.get_json(silent=True)
        if not isinstance(body,dict) or (set(body)!={"code"} and set(body)!={"code","plan"}):abort(400)
        plan=body.get("plan","jchat")
        if not isinstance(plan,str) or plan not in (["jchat"] if hosted_enabled else [])+hosted_sub_plans+(["founder"] if founder_enabled else []):abort(400)
        try:
            with transaction():
                if plan=="jchat":hosted().claim(uid,body["code"])
                elif plan=="founder":founder().claim(uid,acc["email"],body["code"])
                else:
                    hosted_sub().claim(uid,body["code"])
                    if hosted_sub().entitlement(uid)[0]!=products[plan]:raise BillingError("plan mismatch")
        except BillingError:abort(409)
        return jsonify(**access(uid))
    @app.post("/v1/billing/checkout")
    def billing_checkout():
        acc=current_account()
        limit("billing-checkout:"+acc["id"],5,60)
        body=request.get_json(silent=True)
        if not isinstance(body,dict) or set(body)-{"plan","lang"} or not isinstance(body.get("plan"),str) or not isinstance(body.get("lang","zh"),str):abort(400)
        if body.get("plan") in hosted_links:
            status=access(acc["id"])
            if (body["plan"]=="jchat" and status["jchat"]) or (body["plan"]!="jchat" and status["plus"]):abort(409)
            if body["plan"]=="founder":
                try:
                    with transaction():
                        founder().reserve(acc["id"], acc["email"])
                except BillingError:
                    abort(409)
            return jsonify(checkoutUrl=hosted_links[body["plan"]],purchaseCodeRequired=True)
        if founder_enabled and body["plan"]=="founder":abort(503)
        if not configured or not enabled or os.getenv("MEDCORE_CREEM_PROVIDER_BLOCKED")=="1": abort(503)
        b=Billing(db(),provider,products)
        try:
            with transaction():
                row=b.begin(acc["id"],body.get("plan"),body.get("lang","zh"),enabled)
                if row["checkout_url"]: return jsonify(checkoutUrl=row["checkout_url"])
            # The request_id is persisted BEFORE network call. Ambiguous provider failure
            # retries the same request_id, never generates a second billable session.
            co=provider.checkout(row,body.get("lang","zh"))
            with transaction():
                return jsonify(checkoutUrl=b.accept_checkout(row["id"],co))
        except BillingError:
            abort(409)
    @app.post("/v1/billing/webhook")
    def billing_webhook():
        if not configured:abort(503)
        raw=request.get_data(cache=False)
        if not verify(raw,request.headers.get("creem-signature"),webhook_secret):abort(401)
        try:
            event=json.loads(raw)
            if not isinstance(event,dict):abort(400)
        except (ValueError,TypeError):abort(400)
        try:
            # Provider GET is read-only. The transaction prevents concurrent events from
            # applying two competing updates. Retriable failures never acknowledge the event.
            with transaction():
                typ=event.get("eventType"); obj=event.get("object") or {}
                # Dashboard's explicitly test-mode sample never applies to live accounts.
                if isinstance(obj,dict) and obj.get("mode") in ("test","local") and provider.mode=="prod":return "",204
                if isinstance(obj,dict) and obj.get("product") and (typ=="checkout.completed" or (isinstance(typ,str) and typ.startswith("subscription."))):
                    p=ident(obj.get("product"),"prod")
                    if p not in products.values():return "",204 # signed unrelated product; no entitlement
                    if obj.get("mode")==provider.mode:
                        if founder_enabled and typ=="checkout.completed" and p==products["founder"]:
                            founder().ingest(raw,request.headers.get("creem-signature"));return "",204
                        if hosted_enabled and typ=="checkout.completed" and p==products["jchat"]:
                            hosted().ingest(raw,request.headers.get("creem-signature"));return "",204
                        if any(products[k]==p for k in hosted_sub_plans):
                            hosted_sub().ingest(raw,request.headers.get("creem-signature"));return "",204
                if (hosted_enabled or hosted_sub_plans or founder_enabled) and isinstance(obj,dict) and obj.get("mode")==provider.mode and typ in ("refund.created","dispute.created"):
                    if founder_enabled:founder().ingest(raw,request.headers.get("creem-signature"))
                    if hosted_enabled:hosted().ingest(raw,request.headers.get("creem-signature"))
                    if hosted_sub_plans:hosted_sub().ingest(raw,request.headers.get("creem-signature"))
                    if os.getenv("MEDCORE_CREEM_PROVIDER_BLOCKED")=="1":return "",204
                Billing(db(),provider,products).apply(event)
        except BillingError:
            mode_value=obj.get("mode") if isinstance(obj,dict) else None
            app.logger.warning("Verified CREEM event deferred: mode=%s",mode_value if mode_value in ("test","local","prod") else "other-or-missing")
            abort(503)
        return "",204
