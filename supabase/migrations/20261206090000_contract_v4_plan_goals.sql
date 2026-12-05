-- Contract version 4 (docs/contracts.md §2.11, issue #93): study plan goals.
--
--   goal         exam | catch_up | keep_up | revise (existing plans become exam plans)
--   exam_date    now nullable: set exactly when goal = exam
--   target_date  new, optional: "caught up by" / "revised by"; null for exam and keep_up

alter table public.study_plans
  add column goal text not null default 'exam'
    constraint study_plans_goal_check check (goal in ('exam', 'catch_up', 'keep_up', 'revise')),
  add column target_date date,
  alter column exam_date drop not null;

alter table public.study_plans
  add constraint study_plans_exam_date_check
    check ((goal = 'exam') = (exam_date is not null)),
  add constraint study_plans_target_date_check
    check (target_date is null or goal in ('catch_up', 'revise'));
