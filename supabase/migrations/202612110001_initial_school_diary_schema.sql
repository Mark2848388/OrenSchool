create extension if not exists pgcrypto;
create schema if not exists private;

create table public.schools (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  role text not null default 'student' check (role in ('student','teacher','administrator')),
  school_id uuid references public.schools(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.classes (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  name text not null,
  academic_year text not null default '',
  created_at timestamptz not null default now(),
  unique (school_id, name, academic_year)
);
create table public.class_memberships (
  class_id uuid not null references public.classes(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  membership_role text not null check (membership_role in ('student','teacher')),
  created_at timestamptz not null default now(),
  primary key (class_id, user_id)
);
create table public.subjects (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  unique (school_id, name)
);
create table public.lessons (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete restrict,
  teacher_id uuid references public.profiles(id) on delete set null,
  weekday smallint not null check (weekday between 1 and 7),
  lesson_number smallint not null check (lesson_number between 1 and 20),
  starts_at time,
  ends_at time,
  room text not null default '',
  created_at timestamptz not null default now(),
  unique (class_id, weekday, lesson_number)
);
create table public.grades (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  student_id uuid not null references public.profiles(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete restrict,
  teacher_id uuid references public.profiles(id) on delete set null,
  grade_value numeric(4,2) not null check (grade_value >= 1 and grade_value <= 100),
  grade_type text not null default 'Классная работа',
  comment text not null default '',
  graded_on date not null default current_date,
  created_at timestamptz not null default now()
);
create table public.homework (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete restrict,
  teacher_id uuid references public.profiles(id) on delete set null,
  description text not null,
  due_date date not null,
  created_at timestamptz not null default now()
);
create table public.attendance (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  student_id uuid not null references public.profiles(id) on delete cascade,
  lesson_date date not null default current_date,
  status text not null check (status in ('present','absent','late','excused')),
  comment text not null default '',
  marked_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (class_id, student_id, lesson_date)
);

create index class_memberships_user_idx on public.class_memberships(user_id);
create index lessons_class_day_idx on public.lessons(class_id, weekday, lesson_number);
create index grades_student_date_idx on public.grades(student_id, graded_on desc);
create index homework_class_due_idx on public.homework(class_id, due_date);
create index attendance_student_date_idx on public.attendance(student_id, lesson_date desc);

create or replace function private.is_school_admin(p_school_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'administrator' and p.school_id = p_school_id);
$$;
create or replace function private.is_class_member(p_class_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.class_memberships cm where cm.class_id = p_class_id and cm.user_id = (select auth.uid()));
$$;
create or replace function private.can_manage_class(p_class_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.classes c join public.profiles p on p.school_id = c.school_id
    where c.id = p_class_id and p.id = (select auth.uid()) and (
      p.role = 'administrator' or (p.role = 'teacher' and exists (
        select 1 from public.class_memberships cm where cm.class_id = c.id and cm.user_id = p.id and cm.membership_role = 'teacher'
      ))
    )
  );
$$;
create or replace function private.can_view_student(p_student_id uuid, p_class_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_student_id = (select auth.uid()) or private.can_manage_class(p_class_id) or exists (
    select 1 from public.class_memberships mine join public.class_memberships theirs on theirs.class_id = mine.class_id
    where mine.user_id = (select auth.uid()) and mine.membership_role = 'teacher' and theirs.user_id = p_student_id
      and theirs.membership_role = 'student' and mine.class_id = p_class_id
  );
$$;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, full_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'full_name',''), 'student')
  on conflict (id) do nothing;
  return new;
end;
$$;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

create or replace function private.protect_profile_privileges()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is not null
     and (new.role is distinct from old.role or new.school_id is distinct from old.school_id)
     and not exists (
       select 1 from public.profiles actor where actor.id = (select auth.uid())
         and actor.role = 'administrator' and actor.school_id = coalesce(old.school_id, new.school_id)
     ) then
    raise exception 'Only a school administrator can change roles or school assignment';
  end if;
  return new;
end;
$$;
create trigger protect_profile_privileges before update on public.profiles for each row execute procedure private.protect_profile_privileges();

create or replace function private.validate_membership_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_profile_school uuid; v_role text;
begin
  select school_id into v_school from public.classes where id = new.class_id;
  select school_id, role into v_profile_school, v_role from public.profiles where id = new.user_id;
  if v_school is null or v_profile_school is distinct from v_school then raise exception 'User and class must belong to the same school'; end if;
  if new.membership_role is distinct from v_role then raise exception 'Membership role must match the user profile role'; end if;
  return new;
end;
$$;
create trigger validate_membership_scope before insert or update on public.class_memberships for each row execute procedure private.validate_membership_scope();

create or replace function private.validate_lesson_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_subject_school uuid;
begin
  select school_id into v_school from public.classes where id = new.class_id;
  select school_id into v_subject_school from public.subjects where id = new.subject_id;
  if v_school is null or v_subject_school is distinct from v_school then raise exception 'Lesson subject must belong to the class school'; end if;
  if new.teacher_id is not null and not exists (select 1 from public.class_memberships cm where cm.class_id = new.class_id and cm.user_id = new.teacher_id and cm.membership_role = 'teacher') then
    raise exception 'Assigned teacher must be a teacher in this class';
  end if;
  return new;
end;
$$;
create trigger validate_lesson_scope before insert or update on public.lessons for each row execute procedure private.validate_lesson_scope();

create or replace function private.validate_grade_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_subject_school uuid;
begin
  select school_id into v_school from public.classes where id = new.class_id;
  select school_id into v_subject_school from public.subjects where id = new.subject_id;
  if v_school is null or v_subject_school is distinct from v_school then raise exception 'Grade subject must belong to the class school'; end if;
  if not exists (select 1 from public.class_memberships cm where cm.class_id = new.class_id and cm.user_id = new.student_id and cm.membership_role = 'student') then
    raise exception 'Student must be enrolled in the selected class';
  end if;
  return new;
end;
$$;
create trigger validate_grade_scope before insert or update on public.grades for each row execute procedure private.validate_grade_scope();

create or replace function private.validate_homework_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_subject_school uuid;
begin
  select school_id into v_school from public.classes where id = new.class_id;
  select school_id into v_subject_school from public.subjects where id = new.subject_id;
  if v_school is null or v_subject_school is distinct from v_school then raise exception 'Homework subject must belong to the class school'; end if;
  return new;
end;
$$;
create trigger validate_homework_scope before insert or update on public.homework for each row execute procedure private.validate_homework_scope();

create or replace function private.validate_attendance_scope()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.class_memberships cm where cm.class_id = new.class_id and cm.user_id = new.student_id and cm.membership_role = 'student') then
    raise exception 'Student must be enrolled in the selected class';
  end if;
  return new;
end;
$$;
create trigger validate_attendance_scope before insert or update on public.attendance for each row execute procedure private.validate_attendance_scope();

alter table public.schools enable row level security;
alter table public.profiles enable row level security;
alter table public.classes enable row level security;
alter table public.class_memberships enable row level security;
alter table public.subjects enable row level security;
alter table public.lessons enable row level security;
alter table public.grades enable row level security;
alter table public.homework enable row level security;
alter table public.attendance enable row level security;

grant usage on schema public to authenticated;
grant usage on schema private to authenticated;
grant execute on all functions in schema private to authenticated;
revoke all on function public.handle_new_user() from public, anon, authenticated;

grant select on public.schools to authenticated;
grant insert, update on public.schools to authenticated;
grant select, insert, update, delete on public.profiles to authenticated;
revoke update on public.profiles from authenticated;
grant update (full_name) on public.profiles to authenticated;
grant select, insert, update, delete on public.classes, public.class_memberships, public.subjects, public.lessons, public.grades, public.homework, public.attendance to authenticated;

create policy "School members can read their school" on public.schools for select to authenticated using (
  exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.school_id = schools.id)
);
create policy "School administrators manage school" on public.schools for all to authenticated using (private.is_school_admin(id)) with check (private.is_school_admin(id));

create policy "Users read own or school-visible profiles" on public.profiles for select to authenticated using (
  id = (select auth.uid()) or (school_id is not null and private.is_school_admin(school_id)) or exists (
    select 1 from public.class_memberships mine join public.class_memberships theirs on theirs.class_id = mine.class_id
    where mine.user_id = (select auth.uid()) and mine.membership_role = 'teacher' and theirs.user_id = profiles.id and theirs.membership_role = 'student'
  )
);
create policy "Users update own basic profile" on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy "Class members read classes" on public.classes for select to authenticated using (private.is_class_member(id) or private.is_school_admin(school_id));
create policy "Admins manage classes" on public.classes for all to authenticated using (private.is_school_admin(school_id)) with check (private.is_school_admin(school_id));

create policy "Members read class memberships" on public.class_memberships for select to authenticated using (user_id = (select auth.uid()) or private.can_manage_class(class_id));
create policy "Admins manage class memberships" on public.class_memberships for all to authenticated using (
  exists (select 1 from public.classes c where c.id = class_id and private.is_school_admin(c.school_id))
) with check (
  exists (select 1 from public.classes c where c.id = class_id and private.is_school_admin(c.school_id))
);

create policy "School users read subjects" on public.subjects for select to authenticated using (
  exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.school_id = subjects.school_id)
);
create policy "Admins manage subjects" on public.subjects for all to authenticated using (private.is_school_admin(school_id)) with check (private.is_school_admin(school_id));

create policy "Class members read timetable" on public.lessons for select to authenticated using (
  private.is_class_member(class_id) or exists (select 1 from public.classes c where c.id = class_id and private.is_school_admin(c.school_id))
);
create policy "Teachers and admins manage timetable" on public.lessons for all to authenticated using (private.can_manage_class(class_id)) with check (private.can_manage_class(class_id));

create policy "Students and class staff read grades" on public.grades for select to authenticated using (private.can_view_student(student_id, class_id));
create policy "Teachers and admins create grades" on public.grades for insert to authenticated with check (private.can_manage_class(class_id));
create policy "Teachers and admins update grades" on public.grades for update to authenticated using (private.can_manage_class(class_id)) with check (private.can_manage_class(class_id));
create policy "Teachers and admins delete grades" on public.grades for delete to authenticated using (private.can_manage_class(class_id));

create policy "Class members read homework" on public.homework for select to authenticated using (private.is_class_member(class_id) or private.can_manage_class(class_id));
create policy "Teachers and admins manage homework" on public.homework for all to authenticated using (private.can_manage_class(class_id)) with check (private.can_manage_class(class_id));

create policy "Students and class staff read attendance" on public.attendance for select to authenticated using (private.can_view_student(student_id, class_id));
create policy "Teachers and admins create attendance" on public.attendance for insert to authenticated with check (private.can_manage_class(class_id));
create policy "Teachers and admins update attendance" on public.attendance for update to authenticated using (private.can_manage_class(class_id)) with check (private.can_manage_class(class_id));
create policy "Teachers and admins delete attendance" on public.attendance for delete to authenticated using (private.can_manage_class(class_id));
