(() => {
    const { post, element, button, table, render, show, hide, isOpen, openModal, closeModal } = JobUI;

    let menu = null;
    let activeType = null;
    let info = null;
    let targets = {};
    let lastType = null;
    let status = null;

    const card = (label, onclick) => element('button', { className: 'job-item', textContent: label, onclick });

    const cards = nodes => element('div', { className: 'jobs-list' }, ...nodes);

    const buttons = nodes => element('div', { className: 'button-container' }, ...nodes);

    const renderTargets = () => {
        if (!status) {
            return;
        }
        const kinds = activeType.groups.map(group => group.target);
        const labels = kinds.map(kind => targets[kind]).filter(Boolean);
        status.textContent = labels.length ? `Target: ${labels.join(' · ')}` : 'No target';
        document.querySelectorAll('#job-window-body [data-target]').forEach(node => {
            node.disabled = !targets[node.dataset.target];
        });
    };

    const renderInfo = () => {
        render(`${menu.label}: ${info.title}`,
            table(['Info', 'Value'], info.rows.map(row => row.map(String))),
            buttons([button('Back', () => {
                info = null;
                renderMenu();
            })])
        );
        document.querySelector('#job-window-body .button-container').style.marginTop = '15px';
    };

    const renderPicker = () => {
        render(menu.label, cards(menu.types.map(type => card(type.title, () => {
            activeType = type;
            lastType = type.id;
            renderMenu();
        }))));
    };

    const renderActions = () => {
        status = element('div', { className: 'job-window-status' });

        const groups = activeType.groups.map(group => cards(group.actions.map(action => {
            const label = action.id === 'escort' && menu.escorting ? 'Stop Escort' : action.label;
            const node = card(label, () => post('jobMenuAction', { type: activeType.id, action: action.id }));
            node.dataset.target = group.target;
            node.disabled = true;
            return node;
        })));

        const controls = [
            button('Hands Up', () => post('jobMenuHandsUp')),
            button('Refresh Target', () => post('jobMenuRefresh'))
        ];
        if (menu.types.length > 1) {
            controls.push(button('Back', () => {
                activeType = null;
                renderMenu();
            }));
        }

        render(`${menu.label}: ${activeType.title}`, status, ...groups, buttons(controls));
        renderTargets();
    };

    const renderMenu = () => {
        status = null;
        if (info) {
            renderInfo();
        } else if (activeType) {
            renderActions();
        } else {
            renderPicker();
        }
    };

    window.addEventListener('message', ({ data }) => {
        if (data.action === 'jobMenu:open') {
            menu = data;
            info = data.info || null;
            targets = {};
            activeType = menu.types.length === 1
                ? menu.types[0]
                : (info && menu.types.find(type => type.id === lastType)) || null;
            renderMenu();
            show({ name: 'jobMenu', closeEvent: 'jobMenuClose', key: menu.key });
        } else if (data.action === 'jobMenu:close') {
            if (isOpen('jobMenu')) {
                hide();
            }
        } else if (data.action === 'jobMenu:targets') {
            targets = data.targets;
            renderTargets();
        }
    });

    const modal = document.getElementById('editjobmenu');
    const checkboxes = [...modal.querySelectorAll('input[type="checkbox"]')];
    let jobName = null;

    document.getElementById('editjobmenubutton').addEventListener('click', async () => {
        const selectedJob = document.getElementById('EditJob').dataset.jobName;
        const types = await post('getJobMenu', { jobName: selectedJob });
        if (!types) {
            return;
        }

        jobName = selectedJob;
        checkboxes.forEach(checkbox => {
            checkbox.checked = types.includes(checkbox.value);
        });
        document.getElementById('editjobmenu-title').textContent = `Menu Job: ${jobName}`;
        openModal(modal);
    });

    document.getElementById('saveJobMenuButton').addEventListener('click', async () => {
        const types = checkboxes.filter(checkbox => checkbox.checked).map(checkbox => checkbox.value);
        if (await post('updateJobMenu', { jobName, types })) {
            closeModal(modal);
        }
    });

    document.getElementById('editjobmenuclose').addEventListener('click', () => closeModal(modal));
})();
