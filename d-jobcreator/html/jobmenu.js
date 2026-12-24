(() => {
    const { post, openModal, closeModal } = JobUI;

    const panel = document.getElementById('job-menu');
    const heading = document.getElementById('job-menu-label');
    const title = document.getElementById('job-menu-title');
    const status = document.getElementById('job-menu-status');
    const body = document.getElementById('job-menu-body');

    let menu = null;
    let activeType = null;
    let info = null;
    let targets = {};
    let lastType = null;

    const createButton = (label, onClick, enabled = true) => {
        const button = document.createElement('button');
        button.className = 'job-menu-button';
        button.textContent = label;
        button.disabled = !enabled;
        button.addEventListener('click', onClick);
        return button;
    };

    const addGroup = buttons => {
        const group = document.createElement('div');
        group.className = 'job-menu-group';
        group.append(...buttons);
        body.append(group);
    };

    const renderStatus = () => {
        const kinds = activeType ? activeType.groups.map(group => group.target) : [];
        const labels = kinds.map(kind => targets[kind]).filter(Boolean);
        status.textContent = labels.join(' · ') || 'No target';
        body.querySelectorAll('[data-target]').forEach(button => {
            button.disabled = !targets[button.dataset.target];
        });
    };

    const renderInfo = () => {
        title.textContent = info.title;
        status.hidden = true;
        info.rows.forEach(([name, value]) => {
            const row = document.createElement('div');
            const nameElement = document.createElement('span');
            const valueElement = document.createElement('span');
            row.className = 'job-menu-row';
            nameElement.textContent = name;
            valueElement.textContent = value;
            row.append(nameElement, valueElement);
            body.append(row);
        });
        addGroup([createButton('Back', () => {
            info = null;
            render();
        })]);
    };

    const renderPicker = () => {
        title.textContent = 'Job Menu';
        status.hidden = true;
        addGroup(menu.types.map(type => createButton(type.title, () => {
            activeType = type;
            lastType = type.id;
            render();
        })));
    };

    const renderActions = () => {
        title.textContent = activeType.title;
        status.hidden = false;
        activeType.groups.forEach(group => {
            addGroup(group.actions.map(action => {
                const label = action.id === 'escort' && menu.escorting ? 'Stop Escort' : action.label;
                const button = createButton(label, () => post('jobMenuAction', { type: activeType.id, action: action.id }), false);
                button.dataset.target = group.target;
                return button;
            }));
        });

        const buttons = [
            createButton('Hands Up', () => post('jobMenuHandsUp')),
            createButton('Refresh Target', () => post('jobMenuRefresh'))
        ];
        if (menu.types.length > 1) {
            buttons.push(createButton('Back', () => {
                activeType = null;
                render();
            }));
        }
        addGroup(buttons);
        renderStatus();
    };

    const render = () => {
        body.replaceChildren();
        heading.textContent = menu.label;
        if (info) {
            renderInfo();
        } else if (activeType) {
            renderActions();
        } else {
            renderPicker();
        }
    };

    const close = () => {
        if (!panel.hidden) {
            panel.hidden = true;
            post('jobMenuClose');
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
            render();
            panel.hidden = false;
        } else if (data.action === 'jobMenu:close') {
            panel.hidden = true;
        } else if (data.action === 'jobMenu:targets' && menu) {
            targets = data.targets;
            renderStatus();
        }
    });

    window.addEventListener('keydown', event => {
        if (panel.hidden || event.repeat) {
            return;
        }
        if (event.key === 'Escape' || event.key.toUpperCase() === menu.key.toUpperCase()) {
            event.preventDefault();
            close();
        }
    });

    document.getElementById('job-menu-close').addEventListener('click', close);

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

    window.addEventListener('message', ({ data }) => {
        if (data.type === 'jobRenamed' && jobName === data.oldName) {
            jobName = data.newName;
            document.getElementById('editjobmenu-title').textContent = `Menu Job: ${jobName}`;
        }
    });
    document.getElementById('editjobmenuclose').addEventListener('click', () => closeModal(modal));
})();
