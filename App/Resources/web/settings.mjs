// The settings screens, tab for tab and word for word as SettingsView.swift draws them.

const AGENTS = [
  ['claudeCode', 'Claude Code'],
  ['pi', 'pi'],
  ['codex', 'Codex'],
]

const toggle = (key, label) => ({ type: 'toggle', key, label })
const stepper = (key, label, min, max, step = 1) => ({ type: 'stepper', key, label, min, max, step })
const text = (key, label = '') => ({ type: 'text', key, label })
const path = (key, label) => ({ type: 'path', key, label })
const prompt = (key, label) => ({ type: 'prompt', key, label })
const queries = (key) => ({ type: 'queries', key })
const segmented = (key, label, options) => ({ type: 'segmented', key, label, options })

const section = (title, fields, note) => ({ title, fields, note })

export const SETTINGS_TABS = [
  {
    title: 'Appearance',
    sections: [
      section(
        'Appearance',
        [segmented('appearance', 'Theme', [['system', 'System'], ['light', 'Light'], ['dark', 'Dark']])],
        '"System" follows your macOS appearance setting.'
      ),
    ],
  },
  {
    title: 'Discovery',
    sections: [
      section(
        'Auto load',
        [toggle('autoLoad', 'Automatically start a Claude review for every PR')],
        'Reviews every PR at least once, up to the live session limit at a time. Items above the limit wait their turn and show a Queued badge. A queued review never takes a slot from a running agent — it starts when one comes free. Repos without a local clone are reviewed when first opened.'
      ),
      section('Review requests', [toggle('reviewRequestsEnabled', 'Enabled'), queries('reviewRequestQueries')]),
      section('My PRs', [toggle('myPRsEnabled', 'Enabled'), queries('myPRQueries')]),
      section('Issues', [toggle('issuesEnabled', 'Enabled'), queries('issueQueries')]),
      section('Poll interval', [stepper('pollIntervalSeconds', '{} seconds', 30, 3600, 30)]),
      section(
        'Resource limits',
        [
          stepper('maxLiveClaudeSessions', '{} live Claude sessions', 1, 20),
          stepper('maxLiveWebViews', '{} live GitHub pages', 1, 30),
          stepper('idleSessionProtectionMinutes', 'Treat a quiet session as mid-turn for {} minutes', 1, 240, 5),
        ],
        'Each Claude session is a process of roughly 550 MB. Each GitHub page holds its own web content process. Least-recently-opened items are closed above these limits, and reopen where they left off. A session that is mid-turn is never closed.'
      ),
    ],
  },
  {
    title: 'Tools',
    sections: [
      section(
        'Tool paths',
        [path('ghPath', 'gh'), path('gitPath', 'git')],
        'Leave empty to auto-detect from your shell PATH — matches what `which gh` returns in your terminal.'
      ),
    ],
  },
  {
    title: 'Claude',
    sections: [
      section(
        'Default agent',
        [segmented('defaultAgent', '', AGENTS)],
        'Used by any item that has not picked an agent of its own. Change an individual item from the menu beside its Review tab.'
      ),
      section(
        'Extra environment variables for Claude Code',
        [text('claudeEnv')],
        'Prepended before the claude command, exactly as typed. Leave empty for none.'
      ),
      section(
        'Agent binaries',
        [path('claudePath', 'claude'), path('piPath', 'pi'), path('codexPath', 'codex')],
        'Leave empty to auto-detect from your shell PATH — matches what `which claude` returns in your terminal.'
      ),
      section(
        'Claude arguments',
        [text('claudeLaunchArgs')],
        'Appended to the claude command, exactly as typed. The app then appends the launch prompt below (or --resume to continue a session).'
      ),
      section(
        'Launch prompts',
        [prompt('reviewPromptTemplate', 'PR review'), prompt('issuePromptTemplate', 'Issue work')],
        'The first prompt sent when a session starts. Placeholders: {url}, {number}, {owner}, {repo}, {title}. Add your own instructions on the lines below the command — they are passed through to the review. Leave a prompt empty to start the session without one.'
      ),
      section(
        'pi arguments',
        [text('piLaunchArgs')],
        "Appended to the pi command, exactly as typed. Choose the provider and model here, for example --provider anthropic --model '*sonnet*'. Leave empty to use pi's own configured default."
      ),
      section('Extra environment variables for pi', [text('piEnv')]),
      section(
        'pi launch prompts',
        [prompt('piReviewPromptTemplate', 'PR review'), prompt('piIssuePromptTemplate', 'Issue work')],
        'Separate from the Claude Code prompts because pi has no /review or /start-issue command. Same placeholders apply.'
      ),
      section(
        'codex arguments',
        [text('codexLaunchArgs')],
        'Appended to the codex command, exactly as typed. Choose the model here, for example --model gpt-5.5. Use options only: the prompt and the resume subcommand are positional, so a bare word here would be read as one of those.'
      ),
      section('Extra environment variables for codex', [text('codexEnv')]),
      section(
        'codex launch prompts',
        [prompt('codexReviewPromptTemplate', 'PR review'), prompt('codexIssuePromptTemplate', 'Issue work')],
        'codex has no /review or /start-issue command either, so these are prose. codex also refuses to start in a directory its own config does not trust — add a trust_level entry covering your worktree root in ~/.codex/config.toml if a session exits immediately.'
      ),
      section(
        'When an agent hits its limit',
        [
          segmented('agentFailover', '', [['automatic', 'Automatic'], ['manual', 'Manual']]),
          { type: 'select', key: 'failoverAgent', label: 'Hand over to', options: AGENTS },
          stepper('usageWarningPercent', 'Warn at {}% of the allowance', 50, 99),
        ],
        'Codex reports what it has spent on every turn, so this warning arrives while the agent is still working. Claude Code says nothing until it is already blocked, so an item running it shows no percentage. A usage limit stops the agent without a trace, so PR Pilot writes a HANDOVER.md into the worktree and points the next agent at it. Automatic switches the item on its own. Manual offers the switch on the blocked item and waits.'
      ),
      section('Notifications', [toggle('notificationsEnabled', 'Send notification when a review goes idle')]),
    ],
  },
  {
    title: 'Coordinator',
    sections: [
      section(
        'AUTO mode',
        [toggle('coordinatorAuto', 'Start the next step without asking')],
        'Off: PR Pilot tells you and offers the step. On: it starts a review, a fix, or a rebase with a push, one time for each cause. It never merges a PR and never posts a review or a comment. It obeys the live session limit and never stops a running agent. On Claude Code, the sessions AUTO starts launch with deny rules for merge, review, comment and GitHub API writes. On pi and codex the limit rests on the prompt alone.'
      ),
      section(
        'Fix prompts',
        [
          prompt('ciFixPromptTemplate', 'CI fails'),
          prompt('changesFixPromptTemplate', 'Changes requested'),
          prompt('conflictFixPromptTemplate', 'Merge conflict'),
        ],
        'Placeholders: {url}, {number}, {owner}, {repo}, {title}, {base}, {checks}. Keep the lines that forbid a merge, a review, and a comment: the prompt is the only limit on pi and codex.'
      ),
      section(
        'Coordinator agent',
        [prompt('coordinatorPromptTemplate', 'Launch prompt')],
        'The coordinator reads a state file for every ticket and answers your questions. On Claude Code it launches with deny rules for merge, review, comment, GitHub API writes, and git push. On pi and codex the prompt is the only limit.'
      ),
    ],
  },
  { title: 'Remote', sections: [] },
]

export function settingKeys() {
  return SETTINGS_TABS.flatMap((tab) => tab.sections)
    .flatMap((entry) => entry.fields)
    .map((field) => field.key)
}

const QUALIFIERS = [
  'author:', 'review-requested:', 'assignee:', 'mentions:', 'involves:',
  'commenter:', 'user:', 'org:', 'repo:',
]

export function isScoped(query) {
  const lower = query.toLowerCase()
  return QUALIFIERS.some((qualifier) => lower.includes(qualifier))
}
