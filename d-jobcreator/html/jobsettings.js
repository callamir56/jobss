(() => {
    const { post, element, button, confirmButton, table, openModal, closeModal } = JobUI;

    const PALETTE = ['#ffe600', '#ff8c00', '#ff1f1f', '#ff4fa3', '#8e44ff', '#1e6bff', '#19c8ff', '#1fbf3a', '#7b4a1e', '#ffffff', '#808080', '#000000'];

    const modal = document.getElementById('editjobsettings');
    const title = document.getElementById('editjobsettings-title');
    const body = document.getElementById('editjobsettings-body');
    const footer = document.getElementById('editjobsettings-footer');
    const locationModal = document.getElementById('editdutylocation');
    const locationTitle = document.getElementById('editdutylocation-title');
    const locationBody = document.getElementById('editdutylocation-body');

    let jobName = null;
    let sectionId = null;
    let isBusy = false;
    let locationForm = null;

    const note = text => element('div', { className: 'job-window-status', textContent: text });

    const field = (label, ...nodes) => element('div', { className: 'input-group' }, element('label', { textContent: label }), ...nodes);

    const row = (...nodes) => element('div', { className: 'settings-row' }, ...nodes);

    const check = (label, checked, onchange = null) => {
        const input = element('input', { type: 'checkbox', checked, onchange });
        return { input, node: element('label', { className: 'job-menu-option' }, input, label) };
    };

    const select = (options, value) => {
        const node = element('select', {}, ...options.map(([id, label]) => element('option', { value: id, textContent: label })));
        node.value = value;
        return node;
    };

    const markInvalid = input => {
        input.style.borderColor = '#f44336';
        input.style.outline = '1px solid #f44336';
        input.focus();
        input.addEventListener('input', () => {
            input.style.borderColor = '';
            input.style.outline = '';
        }, { once: true });
    };

    const colorField = (label, value) => {
        const input = element('input', { type: 'text', maxLength: 7, spellcheck: false });
        const preview = element('span', { className: 'color-dot' });
        const swatches = PALETTE.map(color => {
            const swatch = element('button', { className: 'color-dot', title: color, onclick: () => set(color) });
            swatch.style.backgroundColor = color;
            swatch.dataset.color = color;
            return swatch;
        });

        const read = () => {
            const match = input.value.trim().match(/^#?([0-9a-f]{6})$/i);
            return match ? `#${match[1].toLowerCase()}` : null;
        };

        const refresh = () => {
            const color = read();
            preview.style.backgroundColor = color || 'transparent';
            swatches.forEach(swatch => swatch.classList.toggle('active', swatch.dataset.color === color));
        };

        const set = color => {
            input.value = color;
            input.dispatchEvent(new Event('input'));
        };

        input.addEventListener('input', refresh);
        set(value);

        return {
            input,
            set,
            read,
            node: field(label, element('div', { className: 'color-field' }, preview, input, ...swatches))
        };
    };

    const numberInput = (value, min, max, step) => element('input', { type: 'number', value, min, max, step });

    const readNumber = input => {
        const value = input.value.trim() === '' ? NaN : Number(input.value);
        const isValid = Number.isFinite(value) && (input.min === '' || value >= Number(input.min)) && (input.max === '' || value <= Number(input.max));
        if (!isValid) {
            markInvalid(input);
            return null;
        }
        return value;
    };

    const readText = input => {
        const value = input.value.trim();
        if (!value) {
            markInvalid(input);
            return null;
        }
        return value;
    };

    const readColor = field => {
        const value = field.read();
        if (!value) {
            markInvalid(field.input);
        }
        return value;
    };

    const collect = readers => {
        const result = {};
        for (const [key, read] of Object.entries(readers)) {
            result[key] = read();
            if (result[key] === null) {
                return null;
            }
        }
        return result;
    };

    const save = async data => {
        if (isBusy) {
            return null;
        }
        isBusy = true;
        try {
            return await post('saveJobSettings', { jobName, section: sectionId, data });
        } finally {
            isBusy = false;
        }
    };

    const saveAndClose = async data => {
        if (await save(data)) {
            closeModal(modal);
        }
    };

    const shortLabel = type => type.label.replace(/Blip$/, '');

    const renderGeneral = data => {
        const label = element('input', { type: 'text', value: data.label, maxLength: 50 });
        const whitelisted = check('Whitelisted', data.whitelisted);

        body.replaceChildren(
            field('Job name (id)', element('input', { type: 'text', value: jobName, disabled: true })),
            field('Job label', label),
            whitelisted.node,
            note(`Blips: ${data.blip || 'Off'}  ·  Duty: ${data.duty ? 'On' : 'Off'}  ·  Duty locations: ${data.locations}`)
        );
        footer.replaceChildren(button('Save', () => {
            const value = readText(label);
            if (value) {
                saveAndClose({ label: value, whitelisted: whitelisted.input.checked });
            }
        }));
    };

    const renderBlip = data => {
        const enabled = check('Show members of this job as circles on the map', data.enabled);
        const color = colorField('Blip color', data.color);
        const description = note('');
        let selected = data.types.find(type => type.id === data.type);

        const describe = () => {
            const seen = data.types.filter(type => selected.sees.includes(type.id)).map(shortLabel);
            const others = selected.seesAll ? 'every other job' : seen.join(', ');
            description.textContent = `Members see their own job${others ? ` and ${others}` : ' only'}`;
        };

        const types = data.types.map(type => {
            const input = element('input', { type: 'radio', name: 'blip-type', checked: type === selected, onchange: () => {
                selected = type;
                color.set(type.color);
                describe();
            } });
            const dot = element('span', { className: 'color-dot' });
            dot.style.backgroundColor = type.color;
            return element('label', { className: 'job-menu-option' }, input, type.label, dot);
        });

        describe();
        body.replaceChildren(
            enabled.node,
            field('Blip type', element('div', { className: 'settings-grid' }, ...types)),
            description,
            color.node,
            note('Another type resets the color and the Blip Permissions of this job to the defaults of that type')
        );
        footer.replaceChildren(button('Save', () => {
            const value = readColor(color);
            if (value) {
                saveAndClose({ enabled: enabled.input.checked, type: selected.id, color: value });
            }
        }));
    };

    const renderPermissions = data => {
        const options = data.jobs.map(job => {
            const option = check(job.label, job.allowed);
            option.name = job.name;
            option.node.title = job.name;
            if (job.type) {
                option.node.append(element('span', { className: 'option-note', textContent: job.type }));
            }
            return option;
        });

        const search = element('input', { type: 'text', placeholder: 'Search job', oninput: () => {
            const value = search.value.trim().toLowerCase();
            options.forEach((option, index) => {
                const job = data.jobs[index];
                option.node.style.display = `${job.label} ${job.name}`.toLowerCase().includes(value) ? '' : 'none';
            });
        } });

        body.replaceChildren(
            note(`Ticked jobs see the members of ${data.label} on their map. Members of ${data.label} always see each other.`),
            search,
            element('div', { className: 'settings-grid settings-scroll' }, ...options.map(option => option.node)),
            note(`${data.label} can see: ${data.sees.join(', ') || 'only its own members'}`),
            ...(data.enabled ? [] : [note('Blips are off for this job, turn them on in Blip Settings')])
        );
        footer.replaceChildren(
            button('Reset to blip type', async () => {
                const result = await save({ reset: true });
                if (result) {
                    renderPermissions(result);
                }
            }),
            button('Save', () => saveAndClose({ allowed: options.filter(option => option.input.checked).map(option => option.name) }))
        );
    };

    const renderDuty = data => {
        const enabled = check('Use Duty for this job', data.enabled);
        const seeOffDuty = check('Off Duty members can still see the blips of others', data.seeOffDuty);
        const start = select([['on', 'On Duty'], ['off', 'Off Duty']], data.startOnDuty ? 'on' : 'off');

        body.replaceChildren(
            enabled.node,
            seeOffDuty.node,
            field('Status of a new member', start),
            note('Off Duty members are never shown on the map. Without Duty, all members count as On Duty.'),
            ...(data.locations ? [] : [note('This job has no Duty Location yet, so members can not change their status')])
        );
        footer.replaceChildren(button('Save', () => saveAndClose({
            enabled: enabled.input.checked,
            seeOffDuty: seeOffDuty.input.checked,
            startOnDuty: start.value === 'on'
        })));
    };

    const formatCoords = location => [location.x, location.y, location.z, location.heading]
        .filter(value => value !== undefined && value !== null).join(', ');

    const renderLocations = data => {
        const rows = data.locations.map(location => [
            location.name,
            element('span', { textContent: formatCoords(location), title: formatCoords(location) }),
            `${location.radius} m`,
            location.blip.enabled ? 'Yes' : 'No',
            [
                button('Edit', () => openLocation(data, location)),
                confirmButton('Delete', async () => {
                    const result = await save({ delete: true, id: location.id });
                    if (result) {
                        renderLocations(result);
                    }
                })
            ]
        ]);

        body.replaceChildren(rows.length
            ? element('div', { className: 'settings-scroll' }, table(['Name', 'Coordinates', 'Radius', 'Map blip', 'Action'], rows))
            : note('No duty locations yet'));
        footer.replaceChildren(button('Add location', () => openLocation(data, null)));
    };

    const parseCoords = value => {
        const numbers = value.replace(/vec(tor)?[234]?/gi, '').match(/-?\d+(\.\d+)?/g) || [];
        return numbers.length === 3 || numbers.length === 4 ? numbers : null;
    };

    const openLocation = (data, location) => {
        const values = location || data.template;
        const name = element('input', { type: 'text', value: values.name, maxLength: 60 });
        const text = element('input', { type: 'text', value: values.text, maxLength: 80 });
        const format = select([['vector3', 'Vector3'], ['vector4', 'Vector4']], location && location.heading === undefined ? 'vector3' : 'vector4');
        const coords = ['x', 'y', 'z', 'heading'].map(axis => numberInput(values[axis] === undefined ? '' : values[axis], axis === 'heading' ? -360 : -20000, axis === 'heading' ? 360 : 20000, 'any'));
        const headingField = field('Heading', coords[3]);
        const radius = numberInput(values.radius, 0.5, 100, 0.5);
        const markerType = select(data.markers.map(marker => [marker.id, marker.label]), values.marker.type);
        const distance = numberInput(values.marker.distance, 1, 200, 1);
        const markerColor = colorField('Marker color', values.marker.color);
        const sprite = numberInput(values.blip.sprite, 1, 2000, 1);
        const blipColor = colorField('Map blip color', values.blip.color);
        const blipOptions = element('div', {}, field('Map blip sprite (number)', sprite), blipColor.node);
        const blipEnabled = check('Show a blip on the map for members', values.blip.enabled, () => refresh());

        const refresh = () => {
            headingField.style.display = format.value === 'vector4' ? '' : 'none';
            blipOptions.style.display = blipEnabled.input.checked ? '' : 'none';
        };

        const setCoords = numbers => {
            format.value = numbers.length === 4 ? 'vector4' : 'vector3';
            coords.forEach((input, index) => {
                input.value = numbers[index] === undefined ? '' : numbers[index];
                input.dispatchEvent(new Event('input'));
            });
            refresh();
        };

        coords.forEach(input => input.addEventListener('paste', event => {
            const numbers = parseCoords(event.clipboardData.getData('text'));
            if (numbers) {
                event.preventDefault();
                setCoords(numbers);
            }
        }));
        format.addEventListener('change', refresh);

        const read = () => collect({
            name: () => readText(name),
            text: () => readText(text),
            x: () => readNumber(coords[0]),
            y: () => readNumber(coords[1]),
            z: () => readNumber(coords[2]),
            ...(format.value === 'vector4' && { heading: () => readNumber(coords[3]) }),
            radius: () => readNumber(radius),
            marker: () => collect({
                type: () => Number(markerType.value),
                distance: () => readNumber(distance),
                color: () => readColor(markerColor)
            }),
            blip: () => blipEnabled.input.checked
                ? collect({ enabled: () => true, sprite: () => readNumber(sprite), color: () => readColor(blipColor) })
                : { ...values.blip, enabled: false }
        });

        locationForm = { id: location ? location.id : undefined, format, read, setCoords };
        locationTitle.textContent = location ? 'Edit location' : 'Add location';
        locationBody.replaceChildren(
            row(field('Name', name), field('Interaction text', text)),
            row(field('Format', format), field('X', coords[0]), field('Y', coords[1]), field('Z', coords[2]), headingField),
            row(field('Interaction radius (m)', radius), field('Marker', markerType), field('Marker distance (m)', distance)),
            markerColor.node,
            blipEnabled.node,
            blipOptions
        );
        refresh();
        openModal(locationModal);
        locationModal.querySelector('.modal-content').scrollTop = 0;
    };

    document.getElementById('dutypositionbutton').addEventListener('click', async () => {
        const form = locationForm;
        const position = await post('getPositionAndHeading');
        const axes = form.format.value === 'vector4' ? ['x', 'y', 'z', 'heading'] : ['x', 'y', 'z'];
        form.setCoords(axes.map(axis => position[axis].toFixed(2)));
    });

    document.getElementById('savedutylocationbutton').addEventListener('click', async () => {
        const location = locationForm.read();
        const result = location && await save({ id: locationForm.id, location });
        if (result) {
            closeModal(locationModal);
            renderLocations(result);
        }
    });

    const sections = {
        general: { title: 'General Settings', render: renderGeneral },
        blip: { title: 'Blip Settings', render: renderBlip },
        permissions: { title: 'Blip Permissions', render: renderPermissions },
        duty: { title: 'Duty Settings', render: renderDuty },
        locations: { title: 'Duty Locations', render: renderLocations }
    };

    const openSection = async id => {
        const selectedJob = document.getElementById('EditJob').dataset.jobName;
        const data = await post('getJobSettings', { jobName: selectedJob, section: id });
        if (!data) {
            return;
        }

        jobName = selectedJob;
        sectionId = id;
        title.textContent = `${sections[id].title}: ${jobName}`;
        sections[id].render(data);
        openModal(modal);
    };

    document.querySelectorAll('[data-job-section]').forEach(node => {
        node.addEventListener('click', () => openSection(node.dataset.jobSection));
    });
    window.addEventListener('message', ({ data }) => {
        if (data.type === 'jobRenamed' && jobName === data.oldName) {
            jobName = data.newName;
            title.textContent = `${sections[sectionId].title}: ${jobName}`;
        }
    });
    document.getElementById('editjobsettingsclose').addEventListener('click', () => closeModal(modal));
    document.getElementById('editdutylocationclose').addEventListener('click', () => closeModal(locationModal));
})();
