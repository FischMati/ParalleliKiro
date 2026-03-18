#!/usr/bin/env python3
"""Check task progress on a remote worker via SSM."""
import boto3, time, os

REGION = os.environ.get("PLIK_REGION", "us-east-2")
WORKER = os.environ.get("PLIK_WORKER_INSTANCE_ID")
JOB_ID = os.environ.get("PLIK_JOB_ID")

if not WORKER or not JOB_ID:
    print("Error: Set PLIK_WORKER_INSTANCE_ID and PLIK_JOB_ID environment variables")
    exit(1)

ssm = boto3.client('ssm', region_name=REGION)
REPO = f'/var/plik/jobs/{JOB_ID}/repo'

script = (
    "set +e; "
    "echo '=== Task progress ==='; "
    f"TASK_FILE=$(find {REPO} -path '*/specs/*/tasks.md' 2>/dev/null | head -1); "
    "if [ -n \"$TASK_FILE\" ]; then "
    "  DONE=$(grep -c '\\[x\\]' $TASK_FILE 2>/dev/null || echo 0); "
    "  TOTAL=$(grep -c '\\[.\\]' $TASK_FILE 2>/dev/null || echo 0); "
    "  echo \"Tasks: $DONE/$TOTAL\"; "
    "fi; "
    "echo; echo '=== Active plik/kiro processes ==='; "
    "ps aux | grep -E 'worker.sh|kiro-cli|plik.sh' | grep -v grep; "
    "echo; echo '=== Debug log tail ==='; "
    f"DLOG=$(ls -t {REPO}/.ralph-logs/debug_*.log 2>/dev/null | head -1); "
    "if [ -n \"$DLOG\" ]; then tail -20 $DLOG; else echo 'No debug log'; fi; "
    "echo; echo '=== output.log last 15 lines ==='; "
    f"tail -15 /var/plik/jobs/{JOB_ID}/output.log 2>/dev/null || echo 'No output.log'"
)

resp = ssm.send_command(
    InstanceIds=[WORKER],
    DocumentName='AWS-RunShellScript',
    Parameters={'commands': [script], 'executionTimeout': ['30']},
    TimeoutSeconds=30,
)
cmd_id = resp['Command']['CommandId']
for _ in range(15):
    time.sleep(3)
    try:
        inv = ssm.get_command_invocation(CommandId=cmd_id, InstanceId=WORKER)
        if inv['Status'] in ('Success', 'Failed', 'Cancelled', 'TimedOut'):
            print(inv.get('StandardOutputContent', ''))
            err = inv.get('StandardErrorContent', '')
            if err:
                print('STDERR:', err)
            break
    except Exception:
        pass
