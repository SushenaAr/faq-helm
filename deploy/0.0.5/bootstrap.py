"""Run once with kubectl access in the release directory. Never print secrets."""
import base64, json, os, secrets, subprocess, urllib.parse
os.umask(0o077)
def k(*args, data=None):
    return subprocess.check_output(['kubectl','-n','faq-bot',*args],input=data)
def get(name):
    obj=k('get','secret',name,'--ignore-not-found','-o','json')
    if obj:
        return {key:base64.b64decode(v).decode() for key,v in json.loads(obj)['data'].items()}
def create(name, **values):
    if not get(name):
        k('create','-f','-',data=json.dumps(dict(apiVersion='v1',kind='Secret',metadata=dict(name=name),stringData=values)).encode())
def dsn(user, password, db):
    return 'postgres://'+user+':'+urllib.parse.quote(password,safe='')+'@faq-bot-pg-rw:5432/'+db+'?sslmode=verify-full&sslrootcert=/pg/ca.crt'
for role in ['app','migrator']:
    creds=get('faq-bot-'+role)
    if not creds or creds['username']!='faq_bot_'+role:
        raise SystemExit('Missing or unexpected CNPG role: '+role)
    create('faq-005-'+role, DATABASE_URL=dsn(creds['username'],creds['password'],'faq_bot'))
def sql(db, query):
    return k('exec','-i','faq-bot-pg-1','-c','postgres','--','psql','-XAtq','-v','ON_ERROR_STOP=1',db,data=query.encode()).strip()
if not get('faq-005-auth'):
    if sql('postgres',"select 1 from pg_roles where rolname='faq_auth_admin' union all select 1 from pg_database where datname='faq_auth'"):
        raise SystemExit('Auth role or database already exists. Restore its Secret first.')
    password=secrets.token_hex(32)
    create('faq-005-auth',GOTRUE_DB_DATABASE_URL=dsn('faq_auth_admin',password,'faq_auth'),GOTRUE_JWT_SECRET=secrets.token_hex(48))
if not sql('postgres',"select 1 from pg_roles where rolname='faq_auth_admin'"):
    password=urllib.parse.urlsplit(get('faq-005-auth')['GOTRUE_DB_DATABASE_URL']).password
    if not password or len(password)!=64 or not password.isalnum():
        raise SystemExit('Unexpected GoTrue database credential format')
    sql('postgres',f"CREATE ROLE faq_auth_admin LOGIN PASSWORD '{password}';")
if not sql('postgres',"select 1 from pg_database where datname='faq_auth'"):
    sql('postgres','CREATE DATABASE faq_auth OWNER faq_auth_admin;')
    sql('faq_auth','''REVOKE CONNECT ON DATABASE faq_auth FROM PUBLIC;
    GRANT CONNECT ON DATABASE faq_auth TO faq_auth_admin;
    CREATE SCHEMA auth AUTHORIZATION faq_auth_admin;
    ALTER ROLE faq_auth_admin IN DATABASE faq_auth SET search_path=auth,public;''')
create('faq-005-api-keys',SUPABASE_KEY=secrets.token_hex(32),AGENT_CURSOR_KEY=secrets.token_hex(32))
key=get('faq-005-api-keys')['SUPABASE_KEY']
create('faq-005-gateway',**{'key.conf':'if ($http_apikey != "'+key+'") { return 403; }'})
