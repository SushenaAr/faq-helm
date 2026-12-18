"""Creates an isolated test account and checks registration, logout and login."""
import ssl, http.cookiejar, urllib.request as u, json, secrets
import os, ipaddress
origin='https://'+str(ipaddress.IPv4Address(os.environ['FAQ_IP']))+':30443'
client=u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile='pki/web.crt')),u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
credentials={'email':'smoke-'+secrets.token_hex(7)+'@example.com','password':secrets.token_urlsafe(27)}
def call(path, body=None, token=None, key=None):
    req=u.Request(origin+'/api/v1/'+path,headers={'Origin':origin,'Content-Type':'application/json'})
    if token: req.add_header('X-CSRF-Token',token)
    if key: req.add_header('Idempotency-Key',key)
    if body is not None: req.data=b'' if body=='' else json.dumps(body).encode()
    try:
        with client.open(req,timeout=12) as res:
            print(path,res.status)
            return json.loads(res.read() or '{}')
    except u.HTTPError as e:
        print(path,e.code,e.read()[:240])
        raise
for op in ['register','login']:
    token=call('auth/csrf')['csrf_token']
    auth=call('auth/'+op,credentials,token)
    assert call('auth/session')['csrf_token']==auth['csrf_token']
    call('agents')
    call('support/tickets')
    call('packages/balance')
    call('packages')
    if op=='login':
        csrf=auth['csrf_token']
        key=secrets.token_hex(16)
        payload=dict(name='Smoke test',website='',description='')
        agent=call('agents',payload,csrf,key)['id']
        assert agent==call('agents',payload,csrf,key)['id']
        path='agents/'+agent
        call(path+'/widget-settings')
        conv=call(path+'/conversations','',csrf,secrets.token_hex(16))
        call('conversations/'+conv['id']+'/messages')
    call('auth/logout',{},auth['csrf_token'])
