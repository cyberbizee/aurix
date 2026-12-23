/* Aurix accuracy and safety fixes. Loaded after the main script; changes display only, not signal rules. */
(function(){
  'use strict';
  try{
    var el=function(id){return document.getElementById(id)};
    /* 1. Remember balance and risk between visits */
    ['bal','risk'].forEach(function(id){var box=el(id);if(!box)return;
      try{var v=localStorage.getItem('aurix_'+id);if(v!==null&&v!==''&&isFinite(+v)){box.value=v;box.dispatchEvent(new Event('input'))}}catch(e){}
      box.addEventListener('input',function(){try{localStorage.setItem('aurix_'+id,box.value)}catch(e){}})});
    /* 2. Warn when one stop would take 5% or more of the balance */
    if(typeof moneyLine==='function'){var oldLine=moneyLine;
      moneyLine=function(p){var out=oldLine(p);try{var bal=+el('bal').value||0,L=lotsFor(p.dist),lots=L.lots<.01?.01:L.lots,loss=lots*M().lot*p.dist,pct=bal>0?loss/bal*100:0;
        if(pct>=5)out='<b class="down-t">This stop would lose '+pct.toFixed(0)+'% of your $'+bal.toFixed(0)+' balance in one trade.</b> '+out}catch(e){}return out}}
    /* 3. The example levels shown during WAIT must not read as a signal */
    var levels=el('levels');
    var fixPreview=function(){var h=levels&&levels.querySelector('.prehead');if(!h||h.getAttribute('data-fixed'))return;
      var side=/BUY/.test(h.textContent)?'buy':'sell';h.setAttribute('data-fixed','1');h.textContent='NO SIGNAL — EXAMPLE ONLY, DO NOT TRADE THESE LEVELS';
      var note=document.createElement('div');note.className='pf';note.textContent='This only shows where the levels would sit if a '+side+' signal fired right now. Aurix has not signalled. Wait for BUY or SELL to appear above.';h.after(note)};
    if(levels){new MutationObserver(fixPreview).observe(levels,{childList:true,subtree:true});fixPreview()}
    /* 4. Dates in the signal history for anything older than today */
    var histTime=function(t){var d=new Date(t),hm=d.toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'});return d.toDateString()===new Date().toDateString()?hm:d.toLocaleDateString([],{day:'numeric',month:'short'})+', '+hm};
    var hist=el('hist');
    var fixHist=function(){try{var rows=hist.querySelectorAll('.h');for(var i=0;i<rows.length&&i<S.hist.length;i++){var sp=rows[i].querySelector('span'),want=histTime(S.hist[i].t);if(sp&&sp.textContent!==want)sp.textContent=want}}catch(e){}};
    if(hist){new MutationObserver(fixHist).observe(hist,{childList:true});fixHist()}
    /* 5. A true rolling 24-hour change, to the nearest 15 minutes, kept current while the page stays open */
    var price24=function(m){var q=m.c&&m.c['15m'],T=Date.now()-864e5;if(q&&q.length>97&&q[0].t<=T){for(var i=q.length-1;i>=0;i--)if(q[i].t<=T)return T-q[i].t>45e4?q[i].c:q[i].o}return null};
    var fix24=function(){try{if(S.mode!=='live')return;var p=price24(S);if(p){S.open24=p;S.dirty=true}}catch(e){}};
    setInterval(fix24,15000);setTimeout(fix24,4000);
  }catch(e){}
})();
