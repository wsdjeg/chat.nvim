-- lua/chat/tools/plan.lua

---@class ChatToolPlanAction
---@field action '"create"'|'"show"'|'"list"'|'"add"'|'"next"'|'"done"'|'"cancel_step"'|'"delete_step"'|'"update_step"'|'"reorder_steps"'|'"pause"'|'"resume"'|'"review"'|'"update_title"'|'"cancel"'|'"reopen"'|'"delete"' Plan action to perform
---@field title? string Plan title (for create, update_title)
---@field steps? string[] Initial steps (for create)
---@field plan_id? string Plan ID
---@field step_content? string Step content (for add, update_step)
---@field step_id? integer Step ID (for done, cancel_step, delete_step, update_step)
---@field step_ids? integer[] Ordered step IDs (for reorder_steps)
---@field notes? string Notes for step completion or cancel reason
---@param pause_reason? string Reason for pausing a plan
---@field status? string Filter by status (for list)
---@field include_project? boolean Include same-dir plans when listing
---@field summary? string Plan summary (for review)
---@field lessons? string[] Lessons learned (for review)
---@field issues? string[] Issues encountered (for review)

---@class ChatToolPlanResult
---@field content? string Result content
---@field error? string Error message

local M = {}
local plan_module = require('chat.plan')
local config = require('chat.config')

---Handle plan tool call
---@param arguments ChatToolPlanAction Tool arguments
---@param ctx ChatToolContext Tool context
---@return ChatToolPlanResult Result with content or error
function M.plan(arguments, ctx)
  local action = arguments.action

  if not action then
    return { error = 'action is required.' }
  end

  if not config.config.memory or not config.config.memory.enable then
    return { error = 'Memory system is not enabled.' }
  end

  -- Create new plan
  if action == 'create' then
    local title = arguments.title
    if not title or title == '' then
      return { error = 'Plan title is required for create action.' }
    end

    -- Defensive: normalize steps string->array
    local steps = arguments.steps
    if type(steps) == 'string' then
      steps = { steps }
    end

    local plan = plan_module.create(title, steps, {
      working_dir = ctx.cwd or vim.fn.getcwd(),
      session = ctx.session,
    })

    return {
      content = string.format(
        '✅ Plan created: **%s**\n'
          .. 'ID: `%s`\n'
          .. 'Steps: %d\n\n'
          .. 'Use `@plan action="next" plan_id="%s"` to start first step.',
        plan.title,
        plan.id,
        #plan.steps,
        plan.id
      ),
    }
  end

  -- List plans (filtered by current session, optionally include same project)
  if action == 'list' then
    local status = arguments.status
    local cwd = ctx.cwd or vim.fn.getcwd()
    local session = ctx.session
    local include_project = arguments.include_project

    local plans = plan_module.list(status, cwd, session, include_project)

    if #plans == 0 then
      local scope = include_project and 'project' or 'session'
      return {
        content = status
            and string.format('No %s plans found in current %s.', status, scope)
          or string.format('No plans found in current %s.', scope),
      }
    end

    local title_scope = include_project and 'Current Project' or 'Current Session'
    local output = { '# 📚 Plans (' .. title_scope .. ')\n' }
    for _, plan in ipairs(plans) do
      local completed = #vim.tbl_filter(function(s)
        return s.status == 'completed'
      end, plan.steps)
      local progress = string.format('%d/%d', completed, #plan.steps)

      table.insert(
        output,
        string.format(
          '- **%s** (`%s`) - %s [%s]',
          plan.title,
          plan.id,
          plan.status,
          progress
        )
      )
    end

    return { content = table.concat(output, '\n') }
  end

  -- All remaining actions require plan_id
  local plan_id = arguments.plan_id
  if not plan_id or plan_id == '' then
    return { error = 'plan_id is required for action: ' .. action }
  end

  -- Show plan details
  if action == 'show' then
    local plan = plan_module.get(plan_id)
    if not plan then
      return { error = 'Plan not found: ' .. plan_id }
    end

    local output = {
      string.format('# 📋 Plan: %s', plan.title),
      string.format('**ID:** %s', plan.id),
      string.format('**Status:** %s', plan.status),
      string.format(
        '**Created:** %s',
        os.date('%Y-%m-%d %H:%M', plan.created_at)
      ),
    }

    if plan.context and plan.context.working_dir then
      local folder = plan.context.working_dir:match('[^/\\]+$')
        or plan.context.working_dir
      table.insert(output, string.format('**Project:** %s', folder))
    end

    table.insert(output, '')
    table.insert(output, '## Steps:')

    for _, step in ipairs(plan.steps) do
      local status_icon = step.status == 'completed' and '✅'
        or step.status == 'in_progress' and '⏳'
        or step.status == 'cancelled' and '❌'
        or '⬜'
      local step_line =
        string.format('%s **%d.** %s', status_icon, step.id, step.content)
      if step.notes and #step.notes > 0 then
        step_line = step_line .. string.format('\n   📝 %s', step.notes)
      end
      table.insert(output, step_line)
    end

    -- Show review details if available
    if plan.review and plan.review.summary and plan.review.summary ~= '' then
      table.insert(output, '')
      table.insert(output, '## Review:')
      table.insert(output, plan.review.summary)
      if plan.review.lessons_learned and #plan.review.lessons_learned > 0 then
        table.insert(output, '')
        table.insert(output, '**Lessons:**')
        for _, lesson in ipairs(plan.review.lessons_learned) do
          table.insert(output, '  - ' .. lesson)
        end
      end
      if plan.review.issues_encountered and #plan.review.issues_encountered > 0 then
        table.insert(output, '')
        table.insert(output, '**Issues:**')
        for _, issue in ipairs(plan.review.issues_encountered) do
          table.insert(output, '  - ' .. issue)
        end
      end
    end

    return { content = table.concat(output, '\n') }
  end

  -- Add step to plan
  if action == 'add' then
    local step_content = arguments.step_content
    if not step_content or step_content == '' then
      return { error = 'step_content is required for add action.' }
    end

    local step, err = plan_module.add_step(plan_id, step_content)
    if not step then
      return { error = err }
    end

    return {
      content = string.format(
        '✅ Step added to plan: **%d.** %s',
        step.id,
        step.content
      ),
    }
  end

  -- Start next step
  if action == 'next' then
    local step, err = plan_module.start_next(plan_id)
    if not step then
      return { error = err or 'No pending steps.' }
    end

    return {
      content = string.format(
        '⏳ **Started Step %d:** %s\n\n'
          .. 'Use `@plan action="done" plan_id="%s" step_id=%d` to mark as completed.',
        step.id,
        step.content,
        plan_id,
        step.id
      ),
    }
  end

  -- Complete step
  if action == 'done' then
    local step_id = arguments.step_id
    if not step_id then
      -- Find current in_progress step
      local plan = plan_module.get(plan_id)
      if not plan then
        return { error = 'Plan not found: ' .. plan_id }
      end

      for _, s in ipairs(plan.steps) do
        if s.status == 'in_progress' then
          step_id = s.id
          break
        end
      end

      if not step_id then
        return { error = 'No step in progress. Use step_id parameter.' }
      end
    end

    local step, err = plan_module.complete_step(plan_id, step_id, arguments.notes)
    if not step then
      return { error = err }
    end

    local plan = plan_module.get(plan_id)
    local is_plan_done = plan.status == 'completed'

    local content =
      string.format('✅ **Completed Step %d:** %s', step.id, step.content)

    if is_plan_done then
      content = content
        .. '\n\n🎉 **All steps completed!**\n'
        .. 'Use `@plan action="review" plan_id="'
        .. plan_id
        .. '"` to add review.'
    end

    return { content = content }
  end

  -- Cancel step
  if action == 'cancel_step' then
    local step_id = arguments.step_id
    if not step_id then
      return { error = 'step_id is required for cancel_step action.' }
    end

    local step, err = plan_module.cancel_step(plan_id, step_id, arguments.notes)
    if not step then
      return { error = err }
    end

    return {
      content = string.format(
        '❌ **Cancelled Step %d:** %s',
        step.id,
        step.content
      ),
    }
  end

  -- Delete step
  if action == 'delete_step' then
    local step_id = arguments.step_id
    if not step_id then
      return { error = 'step_id is required for delete_step action.' }
    end

    local plan, err = plan_module.delete_step(plan_id, step_id)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '🗑️ Step %d deleted from plan: **%s**',
        step_id,
        plan.title
      ),
    }
  end

  -- Update step content
  if action == 'update_step' then
    local step_id = arguments.step_id
    if not step_id then
      return { error = 'step_id is required for update_step action.' }
    end

    local step_content = arguments.step_content
    if not step_content or step_content == '' then
      return { error = 'step_content is required for update_step action.' }
    end

    local step, err = plan_module.update_step(plan_id, step_id, step_content)
    if not step then
      return { error = err }
    end

    return {
      content = string.format(
        '✏️ **Updated Step %d:** %s',
        step.id,
        step.content
      ),
    }
  end

  -- Reorder steps
  if action == 'reorder_steps' then
    local step_ids = arguments.step_ids
    if not step_ids or type(step_ids) ~= 'table' or #step_ids == 0 then
      return { error = 'step_ids is required for reorder_steps action.' }
    end

    local plan, err = plan_module.reorder_steps(plan_id, step_ids)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '🔄 Steps reordered for plan: **%s**',
        plan.title
      ),
    }
  end

  -- Pause plan
  if action == 'pause' then
    local reason = arguments.pause_reason or arguments.notes
    local plan, err = plan_module.pause(plan_id, reason)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '⏸️ **Plan paused:** %s\nReason: %s',
        plan.title,
        reason or 'N/A'
      ),
    }
  end

  -- Resume plan
  if action == 'resume' then
    local plan, err = plan_module.resume(plan_id)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '▶️ **Plan resumed:** %s\n\n'
          .. 'Use `@plan action="next" plan_id="%s"` to continue.',
        plan.title,
        plan_id
      ),
    }
  end

  -- Review completed or abandoned plan
  if action == 'review' then
    local summary = arguments.summary
    -- Defensive: normalize string->array
    local lessons = arguments.lessons
    if type(lessons) == 'string' then lessons = { lessons } end
    local issues = arguments.issues
    if type(issues) == 'string' then issues = { issues } end
    local plan, err =
      plan_module.review_plan(plan_id, summary, lessons, issues)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '📝 **Plan Review Completed:** %s\n\n'
          .. 'Summary: %s\n'
          .. 'Lessons learned: %s\n'
          .. 'Issues: %s',
        plan.title,
        summary or 'N/A',
        lessons and table.concat(lessons, ', ') or 'None',
        issues and table.concat(issues, ', ') or 'None'
      ),
    }
  end

  -- Update plan title
  if action == 'update_title' then
    local title = arguments.title
    if not title or title == '' then
      return { error = 'title is required for update_title action.' }
    end

    local plan, err = plan_module.update_title(plan_id, title)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format('✏️ **Plan title updated:** %s', plan.title),
    }
  end

  -- Cancel (abandon) plan
  if action == 'cancel' then
    local reason = arguments.notes
    local plan, err = plan_module.cancel(plan_id, reason)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '🚫 **Plan abandoned:** %s\nReason: %s',
        plan.title,
        reason or 'N/A'
      ),
    }
  end

  -- Reopen plan
  if action == 'reopen' then
    local plan, err = plan_module.reopen(plan_id)
    if not plan then
      return { error = err }
    end

    return {
      content = string.format(
        '🔓 **Plan reopened:** %s (status: %s)\n\n'
          .. 'Use `@plan action="next" plan_id="%s"` to continue.',
        plan.title,
        plan.status,
        plan_id
      ),
    }
  end

  -- Delete plan
  if action == 'delete' then
    plan_module.delete(plan_id)
    return { content = '🗑️ Plan deleted: ' .. plan_id }
  end

  return { error = 'Unknown action: ' .. action }
end

---Get tool schema for LLM
---@return table Tool schema
function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'plan',
      description = [[
Track multi-step tasks with plans: create steps, work them one at a time (next/done), review when done.

Actions:
- create: Create new plan with title and optional steps
- show: Show plan details by ID (includes review info)
- list: List plans in current session (optional status filter, use include_project for same-dir plans)
- add: Add step to existing plan
- next: Start next pending step
- done: Mark current/completed step as done
- cancel_step: Cancel a step (mark as cancelled)
- delete_step: Delete a step from plan
- update_step: Update step content
- reorder_steps: Reorder steps by providing ordered step IDs
- pause: Pause an in-progress plan
- resume: Resume a paused plan
- review: Review a completed or abandoned plan with summary
- update_title: Update plan title
- cancel: Abandon a plan (mark as abandoned)
- reopen: Reopen a completed or abandoned plan
- delete: Delete a plan

Examples:
@plan action="create" title="Implement feature X" steps=["Design API", "Write code", "Test"]
@plan action="list" status="in_progress"
@plan action="list" include_project=true
@plan action="next" plan_id="plan-20250110-xxxx"
@plan action="done" plan_id="plan-20250110-xxxx" notes="Completed successfully"
@plan action="cancel_step" plan_id="plan-20250110-xxxx" step_id=2 notes="No longer needed"
@plan action="reorder_steps" plan_id="plan-20250110-xxxx" step_ids=[3, 1, 2]
@plan action="pause" plan_id="plan-20250110-xxxx" pause_reason="Waiting for API"
@plan action="cancel" plan_id="plan-20250110-xxxx" notes="Requirements changed"
@plan action="reopen" plan_id="plan-20250110-xxxx"
@plan action="review" plan_id="plan-20250110-xxxx" summary="Feature implemented" lessons=["Lesson 1"]
      ]],
      parameters = {
        type = 'object',
        properties = {
          action = {
            type = 'string',
            enum = {
              'create',
              'show',
              'list',
              'add',
              'next',
              'done',
              'cancel_step',
              'delete_step',
              'update_step',
              'reorder_steps',
              'pause',
              'resume',
              'review',
              'update_title',
              'cancel',
              'reopen',
              'delete',
            },
            description = 'Plan action to perform',
          },
          title = {
            type = 'string',
            description = 'Plan title (for create, update_title)',
          },
          steps = {
            type = 'array',
            items = { type = 'string' },
            description = 'Initial steps (for create)',
          },
          plan_id = { type = 'string', description = 'Plan ID' },
          step_content = {
            type = 'string',
            description = 'Step content (for add, update_step)',
          },
          step_id = {
            type = 'integer',
            description = 'Step ID (for done, cancel_step, delete_step, update_step)',
          },
          step_ids = {
            type = 'array',
            items = { type = 'integer' },
            description = 'Ordered list of step IDs (for reorder_steps)',
          },
          notes = {
            type = 'string',
            description = 'Notes for step completion, or reason for cancel/cancel_step',
          },
          pause_reason = {
            type = 'string',
            description = 'Reason for pausing a plan (for pause action)',
          },
          status = {
            type = 'string',
            description = 'Filter by status (for list)',
          },
          include_project = {
            type = 'boolean',
            description = 'Include plans from same project (working_dir) when listing (default: false, session only)',
          },
          summary = {
            type = 'string',
            description = 'Plan summary (for review)',
          },
          lessons = {
            type = 'array',
            items = { type = 'string' },
            description = 'Lessons learned (for review)',
          },
          issues = {
            type = 'array',
            items = { type = 'string' },
            description = 'Issues encountered (for review)',
          },
        },
        required = { 'action' },
      },
    },
  }
end

---Format tool info for display
---@param action string Action string (JSON)
---@param ctx ChatToolContext Tool context
---@return string Formatted info
function M.info(action, ctx)
  local ok, arguments = pcall(vim.json.decode, action)
  if ok and arguments.action then
    local parts = { 'Plan: ' .. arguments.action }
    if arguments.title then
      table.insert(parts, '"' .. arguments.title .. '"')
    end
    if arguments.plan_id then
      table.insert(parts, '`' .. arguments.plan_id .. '`')
    end
    if arguments.step_id then
      table.insert(parts, 'step ' .. tostring(arguments.step_id))
    end
    return table.concat(parts, ' ')
  end
  return 'Plan'
end

return M

