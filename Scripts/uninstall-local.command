#!/bin/zsh
set -euo pipefail
if [[ $EUID != 0 ]]; then
  print '请在虚拟机的管理员账户运行此文件。输入该账户登录密码以卸载。'
  sudo /bin/zsh "$0"
  exit $?
fi
while read -r task_user task_uid; do
  [[ "$task_uid" == <-> && "$task_uid" -ge 501 ]] || continue
  /bin/launchctl bootout "gui/$task_uid/com.leo.mactime.agent" 2>/dev/null || true
done < <(/usr/bin/dscl . -list /Users UniqueID)
/bin/launchctl bootout system/com.leo.mactime.daemon 2>/dev/null || true
/bin/rm -f /Library/LaunchDaemons/com.leo.mactime.daemon.plist /Library/LaunchAgents/com.leo.mactime.agent.plist
/usr/bin/pkill -x MacTime 2>/dev/null || true
/bin/rm -rf /Applications/MacTime.app
print 'MacTime 已卸载。规则、记录和密钥已保留，重新安装后可恢复。'
