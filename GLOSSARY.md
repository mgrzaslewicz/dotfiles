# Dotfiles

Personal machine setup: configuration files plus the small tools that go with them.

## Language

### Stacked branches

**Trunk**:
The `main` or `master` branch a **Stack** sits on. It is never part of the stack itself.
_Avoid_: Base branch, root

**Stack**:
The ordered chain of branches from the **Trunk** up to a given branch, each one starting from its **Parent**.
_Avoid_: Subbranches, branch chain

**Parent**:
The branch directly below another one in a **Stack**; the lowest branch's parent is the **Trunk**.
_Avoid_: Upstream, base

**Restack**:
Rebasing every branch of a **Stack** onto its **Parent**, bottom first.
_Avoid_: Sync, cascade rebase
