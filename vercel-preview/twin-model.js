// Deterministic synthetic twin, shared by hosted sandbox and portable preview.
export const twinPolicy=Object.freeze({id:'FD-TWIN-POL-023',version:'1.0.0',horizon:6,maxRecords:32,network:false,modelTokens:0,operationalWrites:false});
export const twinScenarios=Object.freeze([
 {id:'steady',name:'Steady operations',demand:1,funding:1,supply:1,transport:1,outage:0},
 {id:'income',name:'AI-era income disruption',demand:1.35,funding:.9,supply:1,transport:1,outage:0},
 {id:'funding',name:'Sponsor withdrawal',demand:1,funding:.55,supply:1,transport:1,outage:0},
 {id:'supply',name:'Food supply disruption',demand:1.1,funding:1,supply:.58,transport:.8,outage:0},
 {id:'runtime',name:'Runtime continuity incident',demand:1,funding:1,supply:1,transport:1,outage:2},
 {id:'compound',name:'Compound ecosystem shock',demand:1.35,funding:.55,supply:.58,transport:.8,outage:2}
]);
export const twinStrategies=Object.freeze([
 {id:'baseline',name:'Current operating plan',reserve:0,capacity:0,partner:0,backup:0},
 {id:'reserve',name:'Ring-fenced food reserve',reserve:120,capacity:0,partner:0,backup:0},
 {id:'diversify',name:'Diversified food partners',reserve:0,capacity:80,partner:350,backup:0},
 {id:'resilience',name:'Combined resilience plan',reserve:120,capacity:80,partner:350,backup:1}
]);
export const twinAgents=Object.freeze([{id:'FD-AGT-001',name:'Eligibility navigator',scope:'Aggregate demand only'},{id:'FD-AGT-012',name:'Funding capacity analyst',scope:'Fictional sponsor runway'},{id:'FD-AGT-003',name:'Food company assurance',scope:'Synthetic contributions'},{id:'FD-AGT-014',name:'Service recovery coordinator',scope:'Recovery checkpoints'},{id:'FD-AGT-015',name:'Trust & assurance reviewer',scope:'Policy and conservation checks'}]);
export function twinSim(scenarioId,strategyId,seed=[121,182,91]){
 const sc=twinScenarios.find(x=>x.id===scenarioId),st=twinStrategies.find(x=>x.id===strategyId);
 if(!sc||!st||!Array.isArray(seed)||seed.length!==3||seed.some(n=>!Number.isInteger(n)||n<1||n>1000))throw Error('Registered scenario, strategy and bounded three-region demand required');
 const price=12,baseCash=5200,baseStock=100,initCash=baseCash-st.reserve*price,initStock=baseStock+st.reserve,rows=[];let cash=initCash,stock=initStock,lastRecovery=null,remainingOutage=Math.max(0,sc.outage-st.backup);
 for(let i=0;i<twinPolicy.horizon;i++){
  const week=i+1,regional=seed.map((x,j)=>({region:['North','Central','South'][j],demand:Math.round(x*sc.demand*(1+i*.025))})),demand=regional.reduce((n,r)=>n+r.demand,0);
  const openingCash=cash,openingStock=stock,contributions=Math.round(2650*sc.funding)+st.partner,inKind=Math.round(95*sc.supply)+Math.floor(st.capacity/2),supplierCapacity=Math.round(330*sc.supply)+st.capacity,deliveryCapacity=Math.round(440*sc.transport);
  const operational=remainingOutage>0?Math.floor(deliveryCapacity*.35):deliveryCapacity;
  const usableDemand=Math.min(demand,operational),purchase=Math.min(supplierCapacity,Math.floor((cash+contributions)/price),Math.max(0,usableDemand-stock-inKind)),spent=purchase*price;
  cash+=contributions-spent;stock+=inKind+purchase;const served=Math.min(demand,operational,stock);stock-=served;let spoilage=Math.max(0,stock-180);stock-=spoilage;
  let remaining=served;for(const r of regional){r.share=served*r.demand/demand;r.served=Math.floor(r.share);remaining-=r.served}
  for(const r of [...regional].sort((a,b)=>(b.share-b.served)-(a.share-a.served)||a.region.localeCompare(b.region))){if(!remaining)break;r.served++;remaining--}
  for(const r of regional){delete r.share;r.unmet=r.demand-r.served;r.coverage=r.served/r.demand}
  let coverage=regional.map(r=>r.coverage),gap=Math.max(...coverage)-Math.min(...coverage),outage=remainingOutage>0;
  if(outage)remainingOutage--;else if(lastRecovery===null)lastRecovery=week;
  const conserved=openingCash+contributions===cash+spent&&openingStock+inKind+purchase===served+stock+spoilage&&served+regional.reduce((n,r)=>n+r.unmet,0)===demand&&regional.reduce((n,r)=>n+r.served,0)===served&&stock>=0&&cash>=0&&gap<=2/Math.min(...regional.map(r=>r.demand));
  if(!conserved)throw Error('Synthetic twin conservation check failed');
  rows.push({week,demand,openingCash,contributions,spent,closingCash:cash,openingStock,inKind,purchase,served,unmet:demand-served,closingStock:stock,spoilage,deliveryCapacity:operational,coverage:served/demand,coverageGap:gap,regional,outage,conserved,risk:served<demand*.8?'High':served<demand?'Watch':'Low',learningCapacity:outage?25:70});
 }
 const sum=k=>rows.reduce((n,r)=>n+r[k],0),demand=sum('demand'),served=sum('served');
 return {scenarioId,strategyId,scenario:sc.name,strategy:st.name,seed:[...seed],policy:twinPolicy.id,version:twinPolicy.version,rows,summary:{demand,served,unmet:demand-served,coverage:served/demand,endingCash:cash,endingStock:stock,totalSpent:sum('spent')+st.reserve*price,totalContributions:sum('contributions'),lostPackages:sum('spoilage'),recoveryWeek:lastRecovery,voluntaryLearningCapacity:sum('learningCapacity'),maxCoverageGap:Math.max(...rows.map(r=>r.coverageGap)),conserved:rows.every(r=>r.conserved)},assumptions:{price,baseCash,baseStock,reservePackages:st.reserve,reserveCost:st.reserve*price,startingCash:initCash,startingStock:initStock,fictional:true,foodIndependent:true,freeEntry:true}};
}
export function twinCompare(scenarioId,strategyId,seed){
 const baseline=twinSim(scenarioId,'baseline',seed),candidate=twinSim(scenarioId,strategyId,seed),b=baseline.summary,c=candidate.summary;
 const benefit=c.served-b.served,cashChange=c.endingCash-b.endingCash,extraCost=c.totalSpent-b.totalSpent,eligible=c.conserved&&c.unmet<=b.unmet&&c.endingCash>=0&&c.maxCoverageGap<=.04;
 const recommendation=!eligible?'Do not advance':benefit>0?'Review resilience benefit and resource trade-offs':'Review baseline; no additional food-access benefit';
 return {baseline,candidate,delta:{benefit,cashChange,extraCost,unmetReduction:b.unmet-c.unmet,recoveryWeeksSaved:(b.recoveryWeek??7)-(c.recoveryWeek??7)},eligible,recommendation,disclaimer:'Model only. Equal aggregate coverage is not evidence of individual fairness or measured social impact. Learning remains voluntary and independent of food access.'};
}
