#!/bin/bash
# READ-ONLY (Eddie's ask, Dec 6): who has signed in to SIN since the Dec 6 relaunch. Names only, no emails.
# SSHes to the SIN VM and runs one SELECT as root via /root/sin-db.env. Changes nothing.
KEY="$HOME/.ssh/sin_oracle"
ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 ubuntu@129.159.179.197 'sudo bash -s' <<'EOF'
. /root/sin-db.env
mariadb -t "$DB_NAME" -e "
SELECT CONCAT(t.firstname,' ',t.lastname) AS member,
       IFNULL(CONCAT(p.firstname,' ',p.lastname,' (',p.district,')'),'-') AS player,
       IFNULL((SELECT GROUP_CONCAT(DISTINCT l.method) FROM sin_link_log l WHERE l.user_id=t.id),'old account') AS how,
       MIN(v.login_time) AS first_in, COUNT(*) AS visits
FROM sin_visit v JOIN tsn_user t ON t.id=v.user_id
LEFT JOIN shuf_player p ON p.id=t.player_id AND t.player_id>0
WHERE v.login_time >= '2026-12-06'
GROUP BY v.user_id ORDER BY first_in DESC;"
mariadb -N "$DB_NAME" -e "SELECT CONCAT('signed-in people: ', COUNT(DISTINCT user_id)) FROM sin_visit WHERE login_time >= '2026-12-06';"
EOF
echo DONE
