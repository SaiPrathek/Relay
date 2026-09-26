# Research notes

Material for the project report, collected while Relay is built. The code and git history record *what* changed; these notes record *why*, what was measured and what did not work, which is what the paper needs.

| File | Contents |
|---|---|
| [LOG.md](LOG.md) | One entry per design iteration: the problem, what was tried, the evidence, the outcome and how it could be used in the paper. Newest last. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | The current system, kept up to date, for the paper's system section. |
| [IDEAS.md](IDEAS.md) | Paper angles, research questions, evaluation plans, figures, related work to look up and open questions. |

## Adding a log entry

Add an entry whenever a problem changes the design, a measurement settles a choice, or an approach is dropped. Record numbers as measured, with the conditions (machine, model, page), and say when something was not verified.

```markdown
## I-NN · Short title (YYYY-MM-DD)

**Problem.** What went wrong or what was needed, and how it showed up.
**Tried.** The approaches, including the ones that failed.
**Evidence.** Measurements, logs, test results.
**Outcome.** What was kept and why. Link commits when there are any.
**For the paper.** Which section it supports, and the lesson in one line.
```
