-- Session management main module
-- All public APIs remain unchanged
local M = {}

local core = require('chat.sessions.core')
local messages = require('chat.sessions.messages')
local progress = require('chat.sessions.progress')
local tools = require('chat.sessions.tools')
local async = require('chat.sessions.async')
local storage = require('chat.sessions.storage')
local share = require('chat.sessions.share')
local retry = require('chat.sessions.retry')
local nudge = require('chat.sessions.nudge')
local cache_probe = require('chat.sessions.cache_probe')

-- ─── Session CRUD ──────────────────────────────────────────────
M.new = core.new
M.new_with_id = core.new_with_id
M.delete = core.delete
M.previous = core.previous
M.next = core.next
M.exists = core.exists
M.get = core.get
M.clear = core.clear
M.retry = core.retry

-- ─── Session State ─────────────────────────────────────────────
M.set_session_prompt = core.set_session_prompt
M.get_session_provider = core.get_session_provider
M.set_session_provider = core.set_session_provider
M.get_session_model = core.get_session_model
M.set_session_model = core.set_session_model
M.get_session_reasoning_effort = core.get_session_reasoning_effort
M.set_session_reasoning_effort = core.set_session_reasoning_effort
M.get_session_asr_engine = core.get_session_asr_engine
M.set_session_asr_engine = core.set_session_asr_engine
M.get_session_pin = core.get_session_pin
M.set_session_pin = core.set_session_pin
M.get_session_disable_force_push = core.get_session_disable_force_push
M.set_session_disable_force_push = core.set_session_disable_force_push
M.get_session_title = core.get_session_title
M.set_session_title = core.set_session_title
M.get_session_allowed_sessions = core.get_session_allowed_sessions
M.allow_session_access = core.allow_session_access
M.revoke_session_access = core.revoke_session_access
M.is_session_allowed = core.is_session_allowed
M.list_accessible_sessions = core.list_accessible_sessions
M.getcwd = core.getcwd
M.change_cwd = core.change_cwd
M.get_upload_dir = core.get_upload_dir
M.set_upload_dir = core.set_upload_dir
M.get_total_tokens = core.get_total_tokens

-- ─── Messages ──────────────────────────────────────────────────
M.append_message = messages.append_message
M.get_messages = messages.get_messages
M.search_messages = messages.search_messages
M.get_request_messages = messages.get_request_messages
M.delete_message = messages.delete_message

-- ─── Progress / Streaming ──────────────────────────────────────
M.on_progress = progress.on_progress
M.on_progress_done = progress.on_progress_done
M.on_progress_partial = progress.on_progress_partial
M.on_progress_exit = progress.on_progress_exit
M.on_progress_reasoning_content = progress.on_progress_reasoning_content
M.get_progress_message = progress.get_progress_message
M.get_progress_reasoning_content = progress.get_progress_reasoning_content
M.is_reasoning_only = progress.is_reasoning_only
M.get_progress_session = progress.get_progress_session
M.get_session_jobid = progress.get_session_jobid
M.set_progress_usage = progress.set_progress_usage
M.set_progress_finish_reason = progress.set_progress_finish_reason
M.get_progress_finish_reason = progress.get_progress_finish_reason
M.get_progress_usage = progress.get_progress_usage
M.set_session_jobid = progress.set_session_jobid
M.is_in_progress = progress.is_in_progress
M.cancel_progress = progress.cancel_progress

-- ─── Tool Calls ────────────────────────────────────────────────
M.on_progress_tool_call = tools.on_progress_tool_call
M.on_progress_tool_call_done = tools.on_progress_tool_call_done
M.get_job_tool_calls = tools.get_job_tool_calls

-- ─── Async Tools ───────────────────────────────────────────────
M.start_async_tool = async.start_async_tool
M.finish_async_tool = async.finish_async_tool
M.has_pending_async_tools = async.has_pending_async_tools
M.clear_cancelled = async.clear_cancelled

-- ─── Tool Results ──────────────────────────────────────────────
M.send_tool_results = tools.send_tool_results
M.on_complete = tools.on_complete

-- ─── Auto-Retry ────────────────────────────────────────────────
M.reset_retry_count = retry.reset_retry_count

-- ─── Auto-Nudge ────────────────────────────────────────────────
M.nudge_if_dirty = nudge.nudge_if_dirty
M.nudge_reset = nudge.reset

-- ─── Storage ───────────────────────────────────────────────────
M.write_cache = storage.write_cache
M.get_cache_path = storage.get_cache_path
M.iter_sessions = storage.iter_sessions
M.set_cache_dir = storage.set_cache_dir

-- ─── Trash (soft delete) ───────────────────────────────────────
M.move_to_trash = storage.move_to_trash
M.read_trash = storage.read_trash
M.list_trash = storage.list_trash
M.restore = storage.restore
M.purge_trash = storage.purge_trash

-- ─── Prefix Cache Observability ────────────────────────────────
M.cache_stats = cache_probe.stats
M.reset_cache_stats = cache_probe.reset

-- ─── Share / Import / Export ───────────────────────────────────
M.save_to_file = share.save_to_file
M.load_from_file = share.load_from_file
M.share = share.share
M.load_from_url = share.load_from_url

-- Initialize: load existing sessions
M.get()

return M

