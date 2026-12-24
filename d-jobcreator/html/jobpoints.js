(() => {
    const { post, element, button, confirmButton, table, render, show, hide, isOpen, openModal, closeModal } = JobUI;

    const user = document.getElementById('job-window-user');
    const money = value => `$${Number(value).toLocaleString('en-US')}`;

    let data = null;
    let pending = false;
    let bossTab = 'employees';
    let shopSearch = '';
    let memberSearch = '';

    const request = async (name, payload) => {
        if (pending) {
            return;
        }
        pending = true;
        try {
            const result = await post(name, payload);
            if (result && isOpen('jobPoint')) {
                data = result;
                views[activeKind]();
            }
        } finally {
            pending = false;
        }
    };

    const boss = (action, value, extra) => request('bossAction', { action, value, extra });

    const empty = text => element('div', { className: 'job-window-status', textContent: text });

    const findGrade = grade => data.grades.find(entry => entry.grade === grade) || { label: String(grade), salary: 0 };

    const cards = entries => element('div', { className: 'jobs-list job-window-summary' }, ...entries.map(([label, value]) =>
        element('div', { className: 'job-item' }, element('span', { textContent: label }), element('span', { textContent: value }))
    ));

    const searchBox = (placeholder, value, entries, onChange) => {
        const filter = () => entries.forEach(({ node, text }) => {
            node.style.display = text.toLowerCase().includes(input.value.trim().toLowerCase()) ? '' : 'none';
        });
        const input = element('input', {
            type: 'text',
            placeholder,
            value,
            oninput: () => {
                onChange(input.value);
                filter();
            }
        });
        filter();
        return element('div', { className: 'job-window-search' }, input);
    };

    const timeAgo = seconds => {
        const units = [['day', 86400], ['hour', 3600], ['minute', 60]];
        const [unit, size] = units.find(([, length]) => seconds >= length) || [];
        if (!unit) {
            return 'just now';
        }
        const count = Math.floor(seconds / size);
        return `${count} ${unit}${count === 1 ? '' : 's'} ago`;
    };

    const memberName = member => {
        const node = element('span', { textContent: member.name });
        return member.identifier === data.identifier ? [node, element('span', { className: 'member-note', textContent: 'You' })] : node;
    };

    const memberStatus = member => {
        const note = member.online ? `ID ${member.id}` : member.lastSeen !== undefined && `Last seen ${timeAgo(member.lastSeen)}`;
        const status = element('span', {
            className: `member-status${member.online ? ' online' : ''}`,
            textContent: member.online ? 'Online' : 'Offline'
        });
        return note ? [status, element('span', { className: 'member-note', textContent: note })] : status;
    };

    const memberRow = member => {
        const { label, salary } = findGrade(member.grade);
        if (member.identifier === data.identifier || member.grade >= data.grade) {
            return [memberName(member), label, money(salary), memberStatus(member), '-'];
        }

        const grades = data.grades.filter(grade => grade.grade <= data.grade);
        const select = element('select', {}, ...grades.map(grade => element('option', { value: grade.grade, textContent: grade.label })));
        select.value = member.grade;
        select.onchange = () => boss('setGrade', member.identifier, Number(select.value));
        return [memberName(member), select, money(salary), memberStatus(member), confirmButton('Fire', () => boss('fire', member.identifier))];
    };

    const bossTabs = {
        employees: {
            label: 'Employees',
            render: () => {
                const list = table(['Name', 'Rank', 'Salary', 'Status', 'Action'], data.members.map(memberRow));
                const entries = [...list.querySelectorAll('tbody tr')].map((node, index) => ({ node, text: data.members[index].name }));
                return [searchBox('Search employee by name', memberSearch, entries, value => {
                    memberSearch = value;
                }), list];
            }
        },
        hire: {
            label: 'Hire',
            render: () => {
                const refresh = element('div', { className: 'button-container' }, button('Refresh', () => boss('refresh')));
                const list = data.candidates.length
                    ? table(['ID', 'Name', 'Current job', 'Distance', 'Action'], data.candidates.map(player => [
                        String(player.id), player.name, player.job, `${player.distance} m`, button('Hire', () => boss('hire', player.id))
                    ]))
                    : empty('No one nearby to hire');
                return [refresh, list];
            }
        },
        outfits: {
            label: 'Outfits',
            render: () => [
                empty('Save puts the clothes you are wearing right now on the rank'),
                table(['Rank', 'Male', 'Female', 'Action'], data.grades.map(grade => {
                    const actions = [button('Save my clothes', () => boss('saveOutfit', grade.grade))];
                    if (grade.male || grade.female) {
                        actions.push(confirmButton('Remove', () => boss('clearOutfit', grade.grade)));
                    }
                    return [grade.label, grade.male ? 'Set' : '-', grade.female ? 'Set' : '-', actions];
                }))
            ]
        },
        money: {
            label: 'Money',
            render: () => {
                const amount = element('input', { type: 'number', min: 1, placeholder: 'Amount' });
                const submit = action => {
                    if (amount.value) {
                        boss(action, Number(amount.value));
                    }
                };
                return element('div', { className: 'job-window-money' },
                    empty(`Society: ${money(data.balance)}  ·  Your cash: ${money(data.cash)}`),
                    amount,
                    element('div', { className: 'button-container' },
                        button('Deposit', () => submit('deposit')),
                        button('Withdraw', () => submit('withdraw'))
                    )
                );
            }
        },
        ranks: {
            label: 'Ranks',
            render: () => table(['Grade', 'Rank', 'Salary', 'Employees', 'Online'], data.grades.map(grade => {
                const members = data.members.filter(member => member.grade === grade.grade);
                return [String(grade.grade), grade.label, money(grade.salary), String(members.length), String(members.filter(member => member.online).length)];
            }))
        }
    };

    const renderBoss = () => {
        const tabs = Object.keys(bossTabs).filter(id => id !== 'money' || data.balance !== false);
        if (!tabs.includes(bossTab)) {
            bossTab = tabs[0];
        }

        const navigation = element('div', { className: 'button-container' }, ...tabs.map(id => button(bossTabs[id].label, () => {
            bossTab = id;
            renderBoss();
        }, id === bossTab ? 'active' : '')));

        const summary = [
            ['Employees', data.members.length],
            ['Online', data.members.filter(member => member.online).length],
            ['Ranks', data.grades.length]
        ];
        if (data.balance !== false) {
            summary.push(['Society', money(data.balance)]);
        }

        user.replaceChildren(data.name, element('span', { textContent: data.gradeLabel }));
        render(`${data.label}: Boss Menu`, cards(summary), navigation, ...[bossTabs[bossTab].render()].flat());
    };

    const renderClothing = () => {
        render('Job Clothes', element('div', { className: 'jobs-list' },
            element('button', { className: 'job-item', textContent: 'Wear job clothes', onclick: () => post('clothingWear') }),
            element('button', { className: 'job-item', textContent: 'Wear my own clothes', onclick: () => post('clothingCivilian') })
        ));
    };

    const renderShop = () => {
        const counts = new Map();
        document.querySelectorAll('#job-window-body .shop-item input').forEach(input => counts.set(input.dataset.name, input.value));

        const items = data.items.map(item => {
            const count = element('input', { type: 'number', min: 1, max: 1000, value: counts.get(item.name) || 1 });
            const buy = account => {
                if (Number(count.value) >= 1) {
                    request('shopBuy', { name: item.name, count: Number(count.value), account });
                }
            };
            count.dataset.name = item.name;

            const node = element('div', { className: 'job-item shop-item' },
                element('div', { className: 'shop-item-row' },
                    element('span', { textContent: item.label }),
                    element('span', { textContent: money(item.price) })
                ),
                count,
                element('div', { className: 'shop-item-row' },
                    button('Cash', () => buy('money')),
                    button('Bank', () => buy('bank'))
                )
            );
            return { node, text: item.label };
        });

        render(`${data.label}: Shop`,
            empty(`Cash: ${money(data.money)}  ·  Bank: ${money(data.bank)}`),
            searchBox('Search item by name', shopSearch, items, value => {
                shopSearch = value;
            }),
            element('div', { className: 'jobs-list' }, ...items.map(item => item.node))
        );
    };

    const views = { boss: renderBoss, clothing: renderClothing, shop: renderShop };
    let activeKind = null;

    window.addEventListener('message', ({ data: message }) => {
        if (message.action === 'jobPoint:open') {
            data = message.data;
            activeKind = message.kind;
            pending = false;
            bossTab = 'employees';
            shopSearch = '';
            memberSearch = '';
            user.replaceChildren();
            document.getElementById('job-window-body').replaceChildren();
            views[activeKind]();
            show({ name: 'jobPoint', closeEvent: 'jobPointClose' });
        } else if (message.action === 'jobPoint:close' && isOpen('jobPoint')) {
            hide();
        }
    });

    const TITLES = { boss: 'Boss menu', clothing: 'Clothing', shop: 'Shop' };
    const modal = document.getElementById('editjobpoint');
    const locationInput = document.getElementById('jobpointlocation');
    const gradeGroup = document.getElementById('jobpointgrade-group');
    const gradeSelect = document.getElementById('jobpointgrade');
    const itemsGroup = document.getElementById('jobpointitems-group');
    const itemSearch = document.getElementById('jobpointsearch');
    const itemResults = document.getElementById('jobpointresults');
    const itemsTable = document.getElementById('jobpointitems');
    const removeButton = document.getElementById('removeJobPointButton');

    let editor = null;

    const parseLocation = value => {
        const numbers = value.replace(/vec(tor)?[234]?/gi, '').match(/-?\d+(\.\d+)?/g) || [];
        if (numbers.length < 3 || numbers.length > 4) {
            return null;
        }
        const [x, y, z] = numbers.map(Number);
        return { x, y, z };
    };

    const renderItems = () => {
        itemsTable.replaceChildren(...(editor.items.length
            ? [table(['Item', 'Price', 'Action'], editor.items.map(item => {
                const price = element('input', { type: 'number', min: 0, value: item.price, oninput: () => {
                    item.price = price.value;
                } });
                const remove = document.getElementById('bin-button-template').content.firstElementChild.cloneNode(true);
                remove.onclick = () => {
                    editor.items = editor.items.filter(entry => entry !== item);
                    renderItems();
                    renderResults();
                };
                return [item.label, price, remove];
            }))]
            : [element('div', { className: 'job-window-status', textContent: 'No items in this shop yet' })]));
    };

    const renderResults = () => {
        const search = itemSearch.value.trim().toLowerCase();
        const matches = search
            ? editor.available.filter(item => !editor.items.some(entry => entry.name === item.name)
                && (item.label.toLowerCase().includes(search) || item.name.toLowerCase().includes(search))).slice(0, 30)
            : [];

        itemResults.replaceChildren(...matches.map(item => element('div', {
            className: 'vehicle-item',
            onclick: () => {
                editor.items.push({ name: item.name, label: item.label, price: '' });
                renderItems();
                renderResults();
                itemsTable.querySelector('tbody tr:last-child input').focus();
            }
        }, element('span', { textContent: item.label }), element('span', { textContent: item.name }))));
        itemResults.style.display = matches.length ? '' : 'none';
    };

    const openEditor = async kind => {
        const jobName = document.getElementById('EditJob').dataset.jobName;
        const result = await post('getJobPoint', { jobName, kind });
        if (!result) {
            return;
        }

        const { point } = result;
        editor = { jobName, kind, available: result.items || [], items: [] };
        document.getElementById('editjobpoint-title').textContent = `${TITLES[kind]}: ${jobName}`;
        locationInput.value = point ? `${point.x}, ${point.y}, ${point.z}` : '';
        locationInput.style.borderColor = '';
        removeButton.style.display = point ? '' : 'none';
        gradeGroup.style.display = kind === 'boss' ? '' : 'none';
        itemsGroup.style.display = kind === 'shop' ? '' : 'none';

        if (kind === 'boss') {
            const grades = result.grades;
            const fallback = grades.find(grade => grade.name === 'boss') || grades[grades.length - 1];
            const selected = point && grades.some(grade => grade.grade === point.grade) ? point.grade : fallback && fallback.grade;
            gradeSelect.replaceChildren(...grades.map(grade => element('option', { value: grade.grade, textContent: `${grade.grade} - ${grade.label}` })));
            gradeSelect.value = selected;
        } else if (kind === 'shop') {
            editor.items = ((point && point.items) || []).map(item => {
                const known = editor.available.find(entry => entry.name === item.name);
                return { name: item.name, label: known ? known.label : `${item.name} (missing)`, price: item.price };
            });
            itemSearch.value = '';
            renderItems();
            renderResults();
        }
        openModal(modal);
    };

    const savePoint = async point => {
        if (await post('saveJobPoint', { jobName: editor.jobName, kind: editor.kind, point })) {
            closeModal(modal);
        }
    };

    const markInvalid = input => {
        input.style.borderColor = '#f44336';
        input.focus();
        input.addEventListener('input', () => {
            input.style.borderColor = '';
        }, { once: true });
    };

    window.addEventListener('message', ({ data }) => {
        if (data.type === 'jobRenamed' && editor && editor.jobName === data.oldName) {
            editor.jobName = data.newName;
            document.getElementById('editjobpoint-title').textContent = `${TITLES[editor.kind]}: ${editor.jobName}`;
        }
    });

    document.getElementById('saveJobPointButton').addEventListener('click', () => {
        const point = parseLocation(locationInput.value);
        if (!point) {
            markInvalid(locationInput);
            return;
        }

        if (editor.kind === 'boss') {
            point.grade = Number(gradeSelect.value);
        } else if (editor.kind === 'shop') {
            const missing = editor.items.findIndex(item => String(item.price).trim() === '');
            if (missing !== -1) {
                markInvalid(itemsTable.querySelectorAll('tbody input')[missing]);
                return;
            }
            point.items = editor.items.map(item => ({ name: item.name, price: Number(item.price) }));
        }
        savePoint(point);
    });

    removeButton.addEventListener('click', () => savePoint(false));

    document.getElementById('jobpointposition').addEventListener('click', async () => {
        locationInput.value = await post('getPosition');
        locationInput.style.borderColor = '';
    });

    itemSearch.addEventListener('input', renderResults);
    document.getElementById('editjobpointclose').addEventListener('click', () => closeModal(modal));
    document.querySelectorAll('[data-job-point]').forEach(node => {
        node.addEventListener('click', () => openEditor(node.dataset.jobPoint));
    });
})();
