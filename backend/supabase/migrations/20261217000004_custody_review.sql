-- ITMS: review of signed custody forms.
--
-- Flow: printed -> uploaded (signed scan + SHA-256) -> extracted (AI or manual
-- reading) -> verified (technician compared it with what was printed) ->
-- approved (data applied to the employee file) | rejected (reason required).
--
-- These triggers add the rules RLS cannot express:
--   * moving a form to verified needs custody.verify, to approved or rejected
--     needs custody.approve; the acting IT user and the time are stamped by
--     the server, whatever the client sent;
--   * the person who uploaded a form cannot approve it alone unless they are
--     an IT manager (two people look at every signature);
--   * the signed file and its hash cannot change once the form is verified.
-- Calls without a signed-in user (SQL editor, service role) are not limited.

create or replace function fn_clearance_review_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  me it_users := current_it_user();
  is_manager boolean;
begin
  if auth.uid() is null or me.id is null then
    return new;
  end if;

  if new.status is distinct from old.status then
    if new.status = 'uploaded' then
      new.uploaded_by_it_id := me.id;
      new.uploaded_at := now();
    elsif new.status = 'extracted' then
      new.extracted_at := coalesce(new.extracted_at, now());
    elsif new.status = 'verified' then
      if not has_perm('custody.verify', null) then
        raise exception 'missing permission custody.verify' using errcode = '42501';
      end if;
      new.verified_by_it_id := me.id;
      new.verified_at := now();
    elsif new.status in ('approved', 'rejected') then
      if not has_perm('custody.approve', null) then
        raise exception 'missing permission custody.approve' using errcode = '42501';
      end if;
      select r.code = 'it_manager' into is_manager from roles r where r.id = me.role_id;
      if new.status = 'approved' and old.uploaded_by_it_id = me.id and old.verified_by_it_id = me.id
         and not coalesce(is_manager, false) then
        raise exception 'the same person uploaded and verified this form; another colleague must approve it'
          using errcode = '42501';
      end if;
      new.approved_by_it_id := me.id;
      new.approved_at := now();
      if new.status = 'approved' then
        new.applied_at := coalesce(new.applied_at, now());
      end if;
    end if;
  end if;

  if old.status in ('verified') and new.status <> 'rejected' and (
       new.signed_file_key is distinct from old.signed_file_key
    or new.signed_file_sha256 is distinct from old.signed_file_sha256) then
    raise exception 'the signed file of a verified form cannot be replaced' using errcode = '42501';
  end if;
  return new;
end $$;

create trigger trg_clearance_review_guard before update on clearance_docs
  for each row execute function fn_clearance_review_guard();

-- Upload of a new signed scan from the app (new row) is stamped the same way.
create or replace function fn_clearance_insert_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if auth.uid() is not null and me.id is not null then
    new.created_by_it_id := me.id;
    if new.status not in ('draft', 'printed', 'uploaded') then
      raise exception 'a new form starts as draft, printed or uploaded' using errcode = '42501';
    end if;
    if new.status = 'uploaded' then
      new.uploaded_by_it_id := me.id;
      new.uploaded_at := now();
    end if;
  end if;
  return new;
end $$;

create trigger trg_clearance_insert_stamp before insert on clearance_docs
  for each row execute function fn_clearance_insert_stamp();
