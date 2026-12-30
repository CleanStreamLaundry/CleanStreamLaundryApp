-- No credentials or access rights are installed by this migration.
begin;
set local lock_timeout = '5s';

create table private.kisi_identities (
  customer uuid primary key,
  alias_id uuid not null unique default gen_random_uuid(),
  actor bigint unique check (actor > 0)
);
create table private.kisi_attempts (
  id uuid primary key,
  customer uuid not null references private.kisi_identities(customer),
  door bigint not null check (door > 0),
  entry_day date not null,
  requested_at timestamptz not null,
  deadline timestamptz not null,
  login_id bigint unique check (login_id > 0),
  assignment_id bigint unique check (assignment_id > 0),
  closed_at timestamptz,
  event_id uuid unique,
  tapped_at timestamptz,
  check (deadline > requested_at and deadline <= requested_at + interval '30 seconds'),
  check ((event_id is null) = (tapped_at is null)),
  check (tapped_at >= date_trunc('second', requested_at) and tapped_at < deadline)
);
create index on private.kisi_attempts(customer, requested_at desc);
create index on private.kisi_attempts(customer, door, entry_day, tapped_at) where tapped_at is not null;
alter table private.kisi_identities enable row level security;
alter table private.kisi_attempts enable row level security;
revoke all on private.kisi_identities, private.kisi_attempts from public, anon, authenticated, service_role;

-- Isolate time-dependent policy so tests can exercise midnight and DST without
-- exposing a client-supplied clock. Only the service RPC below calls this.
create function private.kisi_policy(p_customer uuid, p_door bigint, p_zone text,
  p_live boolean, p_now timestamptz) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare
  today date := (p_now at time zone p_zone)::date;
  first_day date;
  first_tap timestamptz;
  cutoff timestamptz;
  paid bigint;
  wallet uuid;
begin
  select a.id into wallet from public.wallet_accounts a
    where a.user_id=p_customer and a.status='active' for share;
  if not found then return '{"status":"restricted"}'; end if;

  -- Each re-entry carries the date of the original qualifying load, even
  -- across midnight. An additional tap can never advance the first tap.
  select t.entry_day,min(t.tapped_at) into first_day,first_tap
    from private.kisi_attempts t
    where t.customer=p_customer and t.door=p_door and t.tapped_at is not null
      and t.entry_day between today-1 and today
    group by t.entry_day order by t.entry_day desc limit 1;
  if first_tap is not null and p_now < first_tap + interval '5 hours' then
    cutoff := first_tap + interval '5 hours';
  elsif first_day = today then
    return '{"status":"ended"}';
  else
    first_day := today;
    -- The first physical tap must occur on the qualifying local date.
    cutoff := (today+1)::timestamp at time zone p_zone;
  end if;

  select coalesce(sum(l.paid_amount_cents),0) into paid
    from public.wallet_loads l
    join private.topup_refund_provenance p on p.load_id=l.id
    where l.wallet_account_id=wallet and l.user_id=p_customer
      and l.status='succeeded' and l.stripe_payment_intent_id is not null
      and p.stripe_event_id is not null and p.livemode=p_live
      and p.payment_succeeded_at >= first_day::timestamp at time zone p_zone
      and p.payment_succeeded_at < (first_day+1)::timestamp at time zone p_zone
      and p.payment_succeeded_at <= p_now and l.created_at <= p_now
      and not exists (select from private.voluntary_topup_refunds r where r.load_id=l.id
        and r.status not in ('failed','canceled','denied'));
  if paid < 2000 then return '{"status":"load"}'; end if;
  return jsonb_build_object('status','allowed','entry_day',first_day,
    'deadline',least(cutoff, date_trunc('second',p_now)+interval '30 seconds'));
end;
$$;
revoke all on function private.kisi_policy(uuid,bigint,text,boolean,timestamptz)
  from public, anon, authenticated, service_role;

-- Bound to a service-only caller. The Edge function obtains the subject from
-- get_admission_status with the original bearer token. RLS-protected payment
-- provenance must remain unreadable even to generic service-role queries.
create function public.kisi_entry(p_action text, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  subject uuid := (p_data->>'customer')::uuid;
  attempt uuid := (p_data->>'attempt')::uuid;
  door_id bigint := (p_data->>'door')::bigint;
  now_at timestamptz;
  zone text;
  decision jsonb;
  identity_row private.kisi_identities%rowtype;
  ticket private.kisi_attempts%rowtype;
  event_time timestamptz;
begin
  if p_action='tap' then
    event_time := (p_data->>'time')::timestamptz;
    select customer into subject from private.kisi_identities where actor=(p_data->>'actor')::bigint;
  end if;
  if subject is null or door_id is null then return '{"status":"ignored"}'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(subject::text, 485));
  now_at := clock_timestamp();

  if p_action='tap' then
    -- Authenticated events may arrive after cancellation, in reverse order or
    -- more than once. Match provider time, never HTTP receipt time.
    update private.kisi_attempts t set tapped_at=event_time,event_id=(p_data->>'event')::uuid
      where t.customer=subject and t.door=door_id and t.assignment_id is not null
        and t.login_id is not null and event_time >= date_trunc('second',t.requested_at)
        and event_time < t.deadline and event_time <= now_at + interval '2 seconds'
        and (t.closed_at is null or event_time <= t.closed_at)
        -- Some webhooks omit the device id. Never match more than one
        -- ticket, even when the provider timestamp is rounded to a second.
        and (p_data->>'login' is not null or not exists (
          select from private.kisi_attempts later where later.customer=subject and later.door=door_id
            and later.login_id is not null and later.requested_at>t.requested_at
            and date_trunc('second',later.requested_at)<=event_time))
        and (p_data->>'login' is null or t.login_id=(p_data->>'login')::bigint)
        and (t.tapped_at is null or event_time<t.tapped_at)
        and not exists (select from private.kisi_attempts x where x.event_id=(p_data->>'event')::uuid)
      returning * into ticket;
    if not found then return '{"status":"ignored"}'; end if;
  elsif p_action='prior' then
    select * into ticket from private.kisi_attempts t
      where t.customer=subject and t.door=door_id and t.assignment_id is not null
      order by t.requested_at desc limit 1;
    if not found then return '{"status":"empty"}'; end if;
  elsif p_action='reserve' then
    select l.machine_issue_timezone into zone from public."Locations" l
      where l.id=(p_data->>'location')::bigint and l."AfterHoursAvailable" is true;
    if zone is null then return '{"status":"unavailable"}'; end if;
    if exists (select from private.kisi_attempts t where t.customer=subject
      and ((t.closed_at is null and t.deadline>now_at) or t.requested_at>now_at-interval '3 seconds'))
      or exists (select from private.kisi_attempts t where t.id=attempt)
      then return '{"status":"busy"}'; end if;
    decision := private.kisi_policy(subject,door_id,zone,(p_data->>'live')::boolean,now_at);
    if decision->>'status'<>'allowed' then return decision; end if;
    insert into private.kisi_identities(customer) values(subject) on conflict do nothing;
    insert into private.kisi_attempts(id,customer,door,entry_day,requested_at,deadline)
      values(attempt,subject,door_id,(decision->>'entry_day')::date,now_at,
        (decision->>'deadline')::timestamptz) returning * into ticket;
  else
    select * into ticket from private.kisi_attempts t
      where t.customer=subject and t.id=attempt and t.door=door_id;
    if not found then return '{"status":"ignored"}'; end if;
    if p_action='close' then
      update private.kisi_attempts set closed_at=coalesce(closed_at,now_at) where id=attempt;
    elsif ticket.closed_at is not null or ticket.deadline<=now_at then
      return '{"status":"expired"}';
    elsif p_action='bind' then
      update private.kisi_identities set actor=(p_data->>'actor')::bigint
        where customer=subject and actor is null;
      if not found then return '{"status":"ignored"}'; end if;
    elsif p_action='issue' then
      -- Recheck after network I/O, including a concurrent refund, lockout,
      -- first-tap event or location deactivation. Never widen the deadline.
      select l.machine_issue_timezone into zone from public."Locations" l
        where l.id=(p_data->>'location')::bigint and l."AfterHoursAvailable" is true;
      if zone is null then return '{"status":"unavailable"}'; end if;
      decision:=private.kisi_policy(subject,door_id,zone,(p_data->>'live')::boolean,now_at);
      if decision->>'status'<>'allowed' or (decision->>'entry_day')::date<>ticket.entry_day
        or (decision->>'deadline')::timestamptz < ticket.deadline then
        return '{"status":"expired"}';
      end if;
      update private.kisi_attempts set login_id=(p_data->>'login')::bigint,
        assignment_id=(p_data->>'assignment')::bigint where id=attempt and login_id is null
        returning * into ticket;
      if not found then return '{"status":"ignored"}'; end if;
    else
      raise exception 'Unsupported reader operation';
    end if;
  end if;
  select * into identity_row from private.kisi_identities where customer=subject;
  return jsonb_build_object('status','ok','alias',identity_row.alias_id,
    'actor',identity_row.actor,'attempt',ticket.id,'customer',subject,
    'login',ticket.login_id,'assignment',ticket.assignment_id,
    'start',ticket.requested_at,'deadline',ticket.deadline,'closed',ticket.closed_at,
    'tapped',ticket.tapped_at,'ttl_ms',floor(extract(epoch from (ticket.deadline-now_at))*1000));
end;
$$;
revoke all on function public.kisi_entry(text,jsonb) from public, anon, authenticated;
grant execute on function public.kisi_entry(text,jsonb) to service_role;
commit;
