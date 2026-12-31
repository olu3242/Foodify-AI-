// Enhance navigation without hiding links when JavaScript is unavailable.
(()=>{const toggle=document.querySelector('.nav-toggle'),nav=document.querySelector('#main-nav');if(!toggle||!nav)return;
document.documentElement.classList.add('nav-enhanced');
function setOpen(open,restore=false){nav.classList.toggle('is-open',open);toggle.setAttribute('aria-expanded',String(open));if(restore)toggle.focus()}
toggle.addEventListener('click',()=>setOpen(toggle.getAttribute('aria-expanded')!=='true'));
nav.addEventListener('click',e=>{if(e.target.closest('a'))setOpen(false)});
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&toggle.getAttribute('aria-expanded')==='true')setOpen(false,true)});
window.matchMedia('(max-width:1050px)').addEventListener('change',()=>setOpen(false));
})();
(()=>{
const section=document.querySelector('.hero-carousel'),slides=[...section.querySelectorAll('[data-slide]')],dots=[...section.querySelectorAll('[data-dot]')],play=section.querySelector('#play'),status=section.querySelector('#slide-status'),reduced=window.matchMedia('(prefers-reduced-motion: reduce)');let index=0,timer=null,playing=false;
function show(i){index=(i+slides.length)%slides.length;slides.forEach((x,j)=>{x.hidden=j!==index;x.classList.toggle('active',j===index)});dots.forEach((d,j)=>{d.classList.toggle('active',j===index);d.setAttribute('aria-pressed',String(j===index))});status.textContent='Story '+(index+1)+' of '+slides.length}
function clear(){if(timer!==null){clearInterval(timer);timer=null}}
function start(){clear();if(playing&&!document.hidden&&!reduced.matches)timer=setInterval(()=>show(index+1),7000)}
function pause(){playing=false;clear();play.textContent='Play';play.setAttribute('aria-pressed','false');play.setAttribute('aria-label','Play slideshow')}
section.querySelector('#prev').addEventListener('click',()=>{pause();show(index-1)});section.querySelector('#next').addEventListener('click',()=>{pause();show(index+1)});dots.forEach(d=>d.addEventListener('click',()=>{pause();show(Number(d.dataset.dot))}));play.addEventListener('click',()=>{if(playing){pause();return}if(reduced.matches){show(index+1);return}playing=true;play.textContent='Pause';play.setAttribute('aria-pressed','true');play.setAttribute('aria-label','Pause slideshow');start()});section.addEventListener('keydown',e=>{if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();pause();show(index+(e.key==='ArrowLeft'?-1:1))}});section.addEventListener('mouseenter',clear);section.addEventListener('mouseleave',start);section.addEventListener('focusin',clear);section.addEventListener('focusout',e=>{if(!section.contains(e.relatedTarget))start()});document.addEventListener('visibilitychange',()=>document.hidden?clear():start());reduced.addEventListener('change',()=>{if(reduced.matches)pause()});
if(!reduced.matches&&'IntersectionObserver'in window){let observer=new IntersectionObserver(entries=>entries.forEach(e=>{if(e.isIntersecting){e.target.classList.add('revealed');observer.unobserve(e.target)}}),{threshold:.08});document.querySelectorAll('.features article,.roles article').forEach((el,i)=>{el.classList.add('reveal-ready');el.style.transitionDelay=(i%3)*60+'ms';observer.observe(el)})}
})();
