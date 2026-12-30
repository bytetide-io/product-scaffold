## Issue

## Change and verification

Which database objects enforce the change, and which tests prove it?
If `database/access.txt` changed, who gains or loses access, and why?
If the frontend changed, which states did you test? Explain each new line in `web/exceptions.json`.
If you added Go code, what requires it to run outside PostgreSQL?
Who checks this in production, and which switch or alert do they use?

## Independent review

Link the review that names the proposed commit. Include the Terraform plan if
this PR changes infrastructure.
