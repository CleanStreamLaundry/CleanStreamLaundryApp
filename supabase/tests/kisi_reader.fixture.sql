-- Run only against a disposable, empty PostgreSQL cluster.
\set ON_ERROR_STOP on
do $$ begin
  if not exists(select from pg_roles where rolname='anon') then create role anon; end if;
  if not exists(select from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists(select from pg_roles where rolname='service_role') then create role service_role bypassrls; end if;
end $$;
create schema private;
create table public."Locations"(id bigint, "AfterHoursAvailable" boolean, machine_issue_timezone text);
create table public.wallet_accounts(id uuid primary key, user_id uuid, status text);
create table public.wallet_loads(id bigint primary key, wallet_account_id uuid, user_id uuid,
  paid_amount_cents integer, promo_amount_cents integer, stripe_payment_intent_id text,
  status text, created_at timestamptz);
create table private.topup_refund_provenance(load_id bigint, payment_succeeded_at timestamptz,
  stripe_event_id text,livemode boolean);
create table private.voluntary_topup_refunds(load_id bigint,status text);
\ir ../migrations/20261230090000_kisi_reader.sql
do $$
declare
  u uuid:=gen_random_uuid();
  w uuid:=gen_random_uuid();
  zone text:='America/Indiana/Indianapolis';
  now_at timestamptz:='2026-10-26 23:59:50-04';
  first_tap timestamptz:=now_at + interval '6 seconds';
  next_tap timestamptz:=now_at + interval '1 hour';
  ticket jsonb;
  args jsonb;
  event jsonb;
begin
  assert not has_function_privilege('anon','public.kisi_entry(text,jsonb)','execute');
  assert not has_function_privilege('authenticated','public.kisi_entry(text,jsonb)','execute');
  assert has_function_privilege('service_role','public.kisi_entry(text,jsonb)','execute');
  assert not has_table_privilege('authenticated','private.kisi_attempts','select');
  insert into public."Locations" values(1,true,zone);
  insert into public.wallet_accounts values(w,u,'active');
  insert into public.wallet_loads values
    (1,w,u,1999,500,'pi_a','succeeded',now_at-interval '1 minute'),
    (2,w,u,1,0,'pi_b','succeeded',now_at-interval '1 minute'),
    (3,w,u,3000,0,'pi_c','succeeded',now_at-interval '1 day');
  insert into private.topup_refund_provenance values
    (1,now_at-interval '1 minute','evt_a',true),
    (2,now_at-interval '1 minute','evt_b',false),
    (3,now_at-interval '1 day','evt_c',true);
  assert private.kisi_policy(u,4,zone,true,now_at)->>'status'='load','bonus/test/yesterday';
  update private.topup_refund_provenance set livemode=true where load_id=2;
  insert into private.voluntary_topup_refunds values(2,'requested');
  assert private.kisi_policy(u,4,zone,true,now_at)->>'status'='load','pending refund';
  update private.voluntary_topup_refunds set status='denied';
  ticket:=private.kisi_policy(u,4,zone,true,now_at);
  assert ticket->>'status'='allowed','paid loads add up to $20';
  assert (ticket->>'deadline')::timestamptz='2026-10-27 00:00-04','first attempt near midnight';
  insert into private.kisi_identities(customer,actor) values(u,6);
  insert into private.kisi_attempts(id,customer,door,entry_day,requested_at,deadline,login_id,assignment_id)
    values(gen_random_uuid(),u,4,'2026-10-26',now_at,'2026-10-27 00:00-04',5,8);
  assert private.kisi_policy(u,4,zone,true,next_tap)->>'status'='load','request does not start window';
  event:=jsonb_build_object('door',4,'actor',6,'time',first_tap,'event',gen_random_uuid(),'login',5);
  assert public.kisi_entry('tap',event||'{"login":9}'::jsonb)->>'status'='ignored';
  assert public.kisi_entry('tap',event||'{"actor":7}'::jsonb)->>'status'='ignored';
  assert public.kisi_entry('tap',event||'{"door":1}'::jsonb)->>'status'='ignored';
  assert public.kisi_entry('tap',event||jsonb_build_object('time',next_tap))->>'status'='ignored';
  assert public.kisi_entry('tap',event)->>'status'='ok';
  assert public.kisi_entry('tap',event)->>'status'='ignored','idempotence';
  ticket:=private.kisi_policy(u,4,zone,true,next_tap);
  assert ticket->>'status'='allowed' and ticket->>'entry_day'='2026-10-26','cross-midnight re-entry';
  assert private.kisi_policy(u,9,zone,true,next_tap)->>'status'='load','different door';
  insert into private.kisi_attempts(id,customer,door,entry_day,requested_at,deadline,login_id,
    assignment_id,tapped_at,event_id) values(gen_random_uuid(),u,4,'2026-10-26',next_tap,
    next_tap+interval '30 seconds',9,10,next_tap,gen_random_uuid());
  ticket:=private.kisi_policy(u,4,zone,true,first_tap+interval '4 hours 59 minutes 50 seconds');
  assert (ticket->>'deadline')::timestamptz=first_tap+interval '5 hours','shorten at expiry';
  assert private.kisi_policy(u,4,zone,true,first_tap+interval '5 hours')->>'status'='load','no extension';
  update private.kisi_attempts set requested_at=requested_at-interval '10 hours',
    deadline=deadline-interval '10 hours',tapped_at=tapped_at-interval '10 hours';
  assert private.kisi_policy(u,4,zone,true,now_at)->>'status'='ended','same day exhausted';

  -- Fall back in Indiana spans four wall-clock hours and five elapsed hours.
  delete from private.kisi_attempts;
  update public.wallet_loads set created_at='2026-10-31 23:45-04' where id in (1,2);
  update private.topup_refund_provenance set payment_succeeded_at='2026-10-31 23:45-04' where load_id in (1,2);
  insert into private.kisi_attempts(id,customer,door,entry_day,requested_at,deadline,tapped_at,event_id)
    values(gen_random_uuid(),u,4,'2026-10-31','2026-10-31 23:54:59-04','2026-10-31 23:55:20-04',
      '2026-10-31 23:55-04',gen_random_uuid());
  assert private.kisi_policy(u,4,zone,true,'2026-11-01 03:54:59-05')->>'status'='allowed';
  assert private.kisi_policy(u,4,zone,true,'2026-11-01 03:55-05')->>'status'='load';

  -- Exercise the actual reservation under the server clock, independent of fixture date.
  delete from private.kisi_attempts;
  update public.wallet_loads set created_at=clock_timestamp() where id in (1,2);
  update private.topup_refund_provenance set payment_succeeded_at=clock_timestamp() where load_id in (1,2);
  args:=jsonb_build_object('customer',u,'door',4,'attempt',gen_random_uuid(),'location',1,'live',true);
  update public."Locations" set "AfterHoursAvailable"=false;
  assert public.kisi_entry('reserve',args)->>'status'='unavailable';
  update public."Locations" set "AfterHoursAvailable"=true;
  update public.wallet_accounts set status='locked';
  assert public.kisi_entry('reserve',args)->>'status'='restricted';
  update public.wallet_accounts set status='active';
  ticket:=public.kisi_entry('reserve',args);
  assert ticket->>'status'='ok' and (ticket->>'ttl_ms')::integer between 1 and 30000;
  assert public.kisi_entry('reserve',args||jsonb_build_object('attempt',gen_random_uuid()))->>'status'='busy';
  assert public.kisi_entry('close',args||jsonb_build_object('customer',gen_random_uuid()))->>'status'='ignored';
  update public.wallet_accounts set status='locked';
  assert public.kisi_entry('issue',args||'{"login":8,"assignment":9}'::jsonb)->>'status'='expired';
  update public.wallet_accounts set status='active';
  assert public.kisi_entry('issue',args||'{"login":8,"assignment":9}'::jsonb)->>'status'='ok';
  assert public.kisi_entry('close',args)->>'status'='ok';
  assert public.kisi_entry('tap',jsonb_build_object('actor',6,'door',4,'event',gen_random_uuid(),
    'time',clock_timestamp()+interval '1 second'))->>'status'='ignored','tap after cancellation';
  assert public.kisi_entry('issue',args||'{"login":8,"assignment":9}'::jsonb)->>'status'='expired';
end $$;
\echo Kisi SQL assertions passed
