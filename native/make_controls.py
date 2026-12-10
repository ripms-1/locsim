"""Generate native sidebar from V1's existing controls; backend actions stay shared."""
from pathlib import Path
import re
ROOT=Path(__file__).resolve().parents[1]
def render(source):
    source=re.sub(r'<link[^>]+(?:stylesheet|unpkg)[^>]*>','',source)
    source=re.sub(r'<script src="[^"]+"></script>','',source)
    source=source.replace('</style>', '''#map{display:none} #panel{position:relative;top:auto;left:auto;width:100%;max-height:none;border:0;border-radius:0;box-shadow:none;min-height:0} html,body{height:auto} #panel>button{flex:none} </style>''')
    start=source.index("const map=L.map("); end=source.index("let previewToken",start)
    source=source[:start]+'''
const nativeSend=(type,data={})=>window.webkit.messageHandlers.mapBridge.postMessage({type,...data});
let nativeCenter={lat:37.3541,lng:-121.9552},nativeClick=null;
const map={flyTo:(p,z)=>nativeSend('fly',{p,z}),fitBounds:p=>nativeSend('fit',{points:p}),getCenter:()=>nativeCenter,on:(event,fn)=>{if(event==='click')nativeClick=fn}};
const line={setLatLngs:points=>nativeSend('line',{points})};
window.nativeMapClicked=(lat,lng)=>nativeClick?.({latlng:{lat,lng}});
window.nativeCenterChanged=(lat,lng)=>nativeCenter={lat,lng};
window.nativeWaypointDragged=(i,lat,lng)=>{if(i>=0&&i<pts.length){pts[i]=[lat,lng];refreshRoute()}};
let searchID=0;const nativeRequests=new Map();
window.nativeSearchReply=(id,rows,error)=>{const r=nativeRequests.get(id);if(!r)return;clearTimeout(r.timer);nativeRequests.delete(id);error?r.reject(Error(error)):r.resolve(rows)};
function nativeSearch(query){return new Promise((resolve,reject)=>{const id=++searchID;const timer=setTimeout(()=>{nativeRequests.delete(id);reject(Error('Search timed out'))},15000);nativeRequests.set(id,{resolve,reject,timer});nativeSend('search',{id,query})})}
''' +source[end:]
    start=source.index('function showMe(');end=source.index("on($('go')",start)
    source=source[:start]+'''function showMe(p,live){curPos=p;nativeSend('position',{p,live})}
function hideMe(){curPos=null;nativeSend('position',{p:null,live:false})}
function setPending(lat,lng){pending=[lat,lng];nativeSend('pending',{p:pending});$('coords').textContent='Selected: '+lat.toFixed(5)+', '+lng.toFixed(5);$('go').disabled=false}
''' +source[end:]
    source=source.replace('function refreshRoute(){invalidatePreview();line.setLatLngs(pts);','function refreshRoute(){invalidatePreview();line.setLatLngs(pts);nativeSend("waypoints",{points:pts});')
    start=source.index('function addWp(');end=source.index("on($('undo')",start)
    source=source[:start]+'''function addWp(p){pts.push(p);wps.push({remove(){}});refreshRoute()}
''' +source[end:]
    source=source.replace('L.latLngBounds(j.path)','j.path').replace('L.latLngBounds(e.points)','e.points')
    start=source.index("const response=await fetch('https://nominatim");end=source.index('if(seq!==searchSeq)return;',start)
    source=source[:start]+'const rows=await nativeSearch(query);'+source[end:]
    source=source.replace("<h1>LocSim</h1>", "<h1>LocSim</h1><button onclick=\"nativeSend('choose')\">Change device</button>")
    assert 'L.' not in source.split('<script>')[-1], 'Native controls still depend on Leaflet'
    return source
if __name__=='__main__':
    (ROOT/'static').mkdir(exist_ok=True)
    (ROOT/'static/native-controls.html').write_text(render((ROOT/'page.html').read_text()))
