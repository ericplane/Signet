// <signet-line>, a bad connection to play with (src/components/Line.astro). The same 36
// events leave the server under each delivery. line.mjs works out what becomes of them,
// as SignetTest's network does.
import { START, view } from './line-view.mjs';

class SignetLine extends HTMLElement {
    #now = { ...START };

    connectedCallback() {
        for (const input of this.querySelectorAll('input')) {
            input.addEventListener('input', () => {
                this.#now[input.name as 'lag' | 'loss'] = Number(input.value);
                this.#show();
            });
            input.addEventListener('change', () => this.#sweep());
        }
        this.querySelector('.line-seed')!.addEventListener('click', () => {
            this.#now.seed += 1;
            this.#show();
            this.#sweep();
        });
        const copy = this.querySelector<HTMLButtonElement>('.line-copy')!;
        copy.addEventListener('click', async () => {
            try {
                await navigator.clipboard.writeText(view(this.#now).code);
                copy.textContent = 'Copied';
            } catch {
                copy.textContent = 'Select it';
            }
            setTimeout(() => { copy.textContent = 'Copy'; }, 1600);
        });
        for (const control of this.querySelectorAll<HTMLInputElement | HTMLButtonElement>('input, button')) control.disabled = false;
        if ('IntersectionObserver' in window) {
            const observer = new IntersectionObserver(([{ isIntersecting }]) => {
                if (!isIntersecting) return;
                observer.disconnect();
                this.#sweep();
            }, { threshold: 0.5 });
            observer.observe(this);
        }
    }

    #sweep() {
        for (const svg of this.querySelectorAll('.lane svg')) {
            svg.classList.remove('is-sweeping');
            void svg.getBoundingClientRect(); // starts the animation again
            svg.classList.add('is-sweeping');
        }
    }

    #show() {
        const { lanes, code } = view(this.#now);
        this.querySelectorAll('.lane').forEach((lane, i) => {
            lane.querySelector('g')!.innerHTML = lanes[i].lines;
            lane.querySelector('.lane-facts')!.textContent = lanes[i].facts;
        });
        const [lag, loss] = this.querySelectorAll('output');
        lag.textContent = `${this.#now.lag} ms`;
        loss.textContent = `${this.#now.loss}%`;
        this.querySelector('.line-code code')!.textContent = code;
    }
}

if (!customElements.get('signet-line')) customElements.define('signet-line', SignetLine);
