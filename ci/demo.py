import json,sys,datetime as d
out=sys.argv[1]; F='TreasurrKit/Tests/TreasurrKitTests/Fixtures/'
now=d.datetime.now(d.timezone.utc); ago=lambda h:(now-d.timedelta(hours=h)).strftime('%Y-%m-%dT%H:%M:%SZ')
h=json.load(open(F+'dashboard.json')); base=h['services'][0]
down={5:('Radarr health',2),6:('Sonarr health',2),8:('Prowlarr health',100)}
S=[dict(base,name=down[i][0] if i in down else f'Service {i}',up=i not in down,status='down' if i in down else 'up',since=ago(down[i][1] if i in down else 400),uptime24h=.9993,uptime7d=.9993) for i in range(29)]
h.update(services=S,servicesUp=26,servicesTotal=29)
json.dump(h,open(out+'/dashboard.json','w'))
t=json.load(open(F+'stat-torrents.json')); t['data']['summary']['byState']={'seeding':118,'paused':22,'downloading':13,'error':12,'other':11}
json.dump(t,open(out+'/stat-torrents-range-30d.json','w'))
u=json.load(open(F+'stat-uptime.json')); u['data']['services']=S[:7]
u['data']['incidents']=[dict(monitor='A service with a rather long name',start=ago(100),end=ago(74)),dict(monitor='Radarr health',start=ago(2))]
json.dump(u,open(out+'/stat-uptime.json','w'))
