const JobUI = (() => {
    const root = document.getElementById('job-window');
    const frame = root.querySelector('.container');
    const content = root.querySelector('.content');
    const title = document.getElementById('job-window-title');
    const body = document.getElementById('job-window-body');

    let view = null;
    let hideTimer = null;

    const post = async (name, data = {}) => {
        const response = await fetch(`https://${GetParentResourceName()}/${name}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data)
        });
        return response.json();
    };

    const element = (tag, props = {}, ...children) => {
        const node = Object.assign(document.createElement(tag), props);
        node.append(...children);
        return node;
    };

    const button = (label, onclick, className = '') => element('button', {
        className: `action-btn ${className}`.trim(),
        textContent: label,
        onclick
    });

    const confirmButton = (label, onConfirm) => {
        let timer = null;
        const node = button(label, () => {
            if (timer) {
                clearTimeout(timer);
                timer = null;
                node.textContent = label;
                onConfirm();
                return;
            }
            node.textContent = 'Sure?';
            timer = setTimeout(() => {
                timer = null;
                node.textContent = label;
            }, 3000);
        }, 'danger');
        return node;
    };

    const table = (headers, rows) => element('table', { className: 'table-style' },
        element('thead', {}, element('tr', {}, ...headers.map(header => element('th', { textContent: header })))),
        element('tbody', {}, ...rows.map(cells => element('tr', {}, ...cells.map(cell => element('td', {}, ...[cell].flat())))))
    );

    const render = (heading, ...nodes) => {
        const scroll = content.scrollTop;
        title.textContent = heading;
        body.replaceChildren(...nodes);
        content.scrollTop = scroll;
    };

    const show = nextView => {
        view = nextView;
        clearTimeout(hideTimer);
        content.scrollTop = 0;
        root.style.display = 'flex';
        setTimeout(() => {
            if (view) {
                frame.style.opacity = 1;
                frame.style.transform = 'scale(1)';
            }
        }, 50);
    };

    const hide = () => {
        if (!view) {
            return;
        }
        view = null;
        frame.style.opacity = 0;
        frame.style.transform = 'scale(0.8)';
        clearTimeout(hideTimer);
        hideTimer = setTimeout(() => {
            root.style.display = 'none';
        }, 400);
    };

    const close = () => {
        if (view) {
            const { closeEvent } = view;
            hide();
            post(closeEvent);
        }
    };

    const isOpen = name => view !== null && view.name === name;

    const openModal = modal => {
        clearTimeout(modal.hideTimer);
        modal.style.display = 'flex';
        modal.style.opacity = 0;
        modal.style.transform = 'scale(0.8)';
        setTimeout(() => {
            modal.style.opacity = 1;
            modal.style.transform = 'scale(1)';
        }, 50);
    };

    const closeModal = modal => {
        modal.style.opacity = 0;
        modal.style.transform = 'scale(0.8)';
        modal.hideTimer = setTimeout(() => {
            modal.style.display = 'none';
        }, 300);
    };

    window.addEventListener('keydown', event => {
        if (!view || event.repeat) {
            return;
        }
        if (event.key === 'Escape' || (view.key && event.key.toUpperCase() === view.key.toUpperCase())) {
            event.preventDefault();
            close();
        }
    });

    document.getElementById('job-window-close').addEventListener('click', close);

    return { post, element, button, confirmButton, table, render, show, hide, isOpen, openModal, closeModal };
})();
